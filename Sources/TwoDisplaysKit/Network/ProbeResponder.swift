import Foundation

/// The listener side of the network probe: answers pings at once, counts the probe traffic and
/// reports what arrived at the end of each phase.
public final class ProbeResponder: @unchecked Sendable {
    public struct Summary: Sendable {
        /// Whether the sender introduced itself. Connecting by a Bonjour name races several
        /// addresses: the losing connections close without a hello and are not sessions.
        public var greeted = false
        public var pings = 0
        public var probeBytes = 0
        public var path: PathInfo?
        public var error: ConnectionError?
    }

    private let connection: MessageConnection
    private let makeHello: @Sendable () -> Hello

    // Touched only from the connection's queue (its event handler).
    private var reports: [ProbePhase: ReceiverReport] = [:]
    private var summary = Summary()

    public init(connection: MessageConnection, hello: @escaping @Sendable () -> Hello) {
        self.connection = connection
        makeHello = hello
    }

    /// Runs until the connection closes, then calls `onEnd` once.
    public func run(onEnd: @escaping @Sendable (Summary) -> Void) {
        connection.start { [self] event in
            switch event {
            case .ready(let path):
                summary.path = path
            case .message(let message, let arrivedAt):
                handle(message, arrivedAt: arrivedAt)
            case .closed(let error):
                summary.error = error
                onEnd(summary)
            }
        }
    }

    public func cancel() {
        connection.cancel()
    }

    private func handle(_ message: Message, arrivedAt: UInt64) {
        switch message {
        case .hello:
            summary.greeted = true
            connection.send(.hello(makeHello()))
        case .ping(let ping):
            summary.pings += 1
            connection.send(.pong(Pong(sequence: ping.sequence, pingSentAt: ping.sentAt, receivedAt: arrivedAt, sentAt: MonotonicClock.now())))
        case .probeData(let data):
            let size = data.payloadSize + Wire.headerSize
            summary.probeBytes += size
            var report = reports[data.phase] ?? ReceiverReport(phase: data.phase)
            if report.firstArrivalAt == nil {
                report.firstArrivalAt = arrivedAt
                report.firstMessageBytes = size
            }
            report.messages += 1
            report.bytes += size
            report.lastArrivalAt = arrivedAt
            if data.phase == .video {
                report.arrivals.append(.init(sequence: data.sequence, sentAt: data.sentAt, arrivedAt: arrivedAt))
            }
            if data.isLast {
                connection.send(.stats(report))
                reports[data.phase] = nil
            } else {
                reports[data.phase] = report
            }
        case .pong, .stats, .videoFrame, .keyframeRequest, .frameAck, .pairing, .senderStats, .overlay, .tileUpdate, .verify, .verifyResult:
            // Not part of the network probe.
            break
        }
    }
}
