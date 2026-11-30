import Foundation
import Network
import TwoDisplaysKit

/// A TCP relay on 127.0.0.1 between the probe and its listener that degrades the link on demand:
///
/// - `normal`: passes the bytes as they come;
/// - `slow`: adds a delay in each direction and, optionally, caps the rate;
/// - `stalled`: holds every byte until the mode changes (a Wi-Fi hiccup);
/// - `dropped`: closes every connection at once (the link went away).
public final class ThrottledLink: @unchecked Sendable {
    public enum Mode: Equatable, Sendable {
        case normal
        /// - delay: seconds added in each direction.
        /// - bytesPerSecond: nil for no cap.
        case slow(delay: Double, bytesPerSecond: Double?)
        case stalled
        case dropped
    }

    private let targetPort: UInt16
    /// Bytes the relay holds per direction before it stops reading (then TCP pushes back).
    fileprivate let bufferLimit: Int
    private let queue = DispatchQueue(label: "local.2displays.tests.throttled-link")
    private var listener: NWListener?

    // Touched only on `queue`.
    private var mode = Mode.normal
    private var pumps: [Pump] = []
    private var connections: [NWConnection] = []

    public init(targetPort: UInt16, bufferLimit: Int = 1 << 20) {
        self.targetPort = targetPort
        self.bufferLimit = bufferLimit
    }

    /// Starts the relay and returns its port: the probe connects there instead of the listener.
    public func start() async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any)
        self.listener = listener
        let resumed = Once()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            listener.newConnectionHandler = { [weak self] inbound in self?.accept(inbound) }
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if resumed.claim() { continuation.resume(returning: listener.port?.rawValue ?? 0) }
                case .failed(let error), .waiting(let error):
                    if resumed.claim() { continuation.resume(throwing: error) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func set(_ newMode: Mode) {
        queue.async { [self] in
            mode = newMode
            if newMode == .dropped {
                connections.forEach { $0.cancel() }
                connections.removeAll()
                pumps.removeAll()
            } else {
                pumps.forEach { $0.drain() }
            }
        }
    }

    public func stop() {
        queue.async { [self] in
            listener?.cancel()
            connections.forEach { $0.cancel() }
            connections.removeAll()
            pumps.removeAll()
        }
    }

    // MARK: - On the queue

    private func accept(_ inbound: NWConnection) {
        guard mode != .dropped, let port = NWEndpoint.Port(rawValue: targetPort) else {
            inbound.cancel()
            return
        }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let outbound = NWConnection(host: "127.0.0.1", port: port, using: parameters)
        connections += [inbound, outbound]
        let closeBoth: @Sendable () -> Void = { inbound.cancel(); outbound.cancel() }
        let up = Pump(from: inbound, to: outbound, link: self, onEnd: closeBoth)
        let down = Pump(from: outbound, to: inbound, link: self, onEnd: closeBoth)
        pumps += [up, down]
        for connection in [inbound, outbound] {
            connection.stateUpdateHandler = { state in
                if case .failed = state { closeBoth() }
            }
            connection.start(queue: queue)
        }
        up.receive()
        down.receive()
    }

    fileprivate var currentMode: Mode { mode }

    fileprivate func schedule(after nanoseconds: UInt64, _ work: @escaping @Sendable () -> Void) {
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(min(nanoseconds, UInt64(Int.max)))), execute: work)
    }

    /// One direction of the relay. Touched only on the link's queue.
    final class Pump: @unchecked Sendable {
        private let from: NWConnection
        private let to: NWConnection
        /// Weak: callbacks may still arrive after the test released the link.
        private weak var link: ThrottledLink?
        private let onEnd: @Sendable () -> Void

        private var items: [(release: UInt64, data: Data)] = []
        private var queuedBytes = 0
        private var lastRelease: UInt64 = 0
        private var nextFree: UInt64 = 0
        private var paused = false
        private var timerAt: UInt64?
        private var ended = false

        /// Above this, the relay stops reading, so TCP pushes back on the sender.
        private let limit: Int

        init(from: NWConnection, to: NWConnection, link: ThrottledLink, onEnd: @escaping @Sendable () -> Void) {
            self.from = from
            self.to = to
            self.link = link
            self.onEnd = onEnd
            limit = link.bufferLimit
        }

        func receive() {
            from.receive(minimumIncompleteLength: 1, maximumLength: min(64 * 1024, limit)) { [self] data, _, isComplete, error in
                if let data, !data.isEmpty { enqueue(data) }
                if isComplete || error != nil {
                    ended = true
                    drain()
                    return
                }
                if queuedBytes < limit { receive() } else { paused = true }
            }
        }

        private func enqueue(_ data: Data) {
            let now = MonotonicClock.now()
            var delay: UInt64 = 0
            var departure = now
            if case .slow(let seconds, let rate) = link?.currentMode {
                delay = UInt64(seconds * 1_000_000_000)
                if let rate, rate > 0 {
                    let start = max(now, nextFree)
                    nextFree = start + UInt64(Double(data.count) / rate * 1_000_000_000)
                    departure = nextFree
                }
            }
            let release = max(departure + delay, lastRelease)
            lastRelease = release
            items.append((release, data))
            queuedBytes += data.count
            drain()
        }

        func drain() {
            guard let link else {
                from.cancel()
                to.cancel()
                return
            }
            guard link.currentMode != .stalled, link.currentMode != .dropped else { return }
            let now = MonotonicClock.now()
            while let first = items.first, first.release <= now {
                items.removeFirst()
                queuedBytes -= first.data.count
                to.send(content: first.data, completion: .idempotent)
            }
            if paused && queuedBytes < limit {
                paused = false
                receive()
            }
            if let first = items.first {
                if timerAt.map({ $0 > first.release }) ?? true {
                    timerAt = first.release
                    link.schedule(after: first.release &- now) { [self] in
                        timerAt = nil
                        drain()
                    }
                }
            } else if ended {
                onEnd()
            }
        }
    }
}

/// Resumes a continuation once.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }
}
