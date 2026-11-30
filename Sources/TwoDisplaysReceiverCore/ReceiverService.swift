import Foundation
import TwoDisplaysKit

/// The receiver app's service: listens, announces itself on Bonjour (`role=receiver`) and runs one
/// session at a time.
///
/// Connecting by a Bonjour name opens several connections at once (Happy Eyeballs); only the one
/// that says hello with an acceptable offer becomes the session. A second sender is refused while
/// a session is on. Here, not in the app, so the end-to-end tests run this same code on loopback.
public final class ReceiverService: @unchecked Sendable {
    public struct Callbacks: Sendable {
        public var started: @MainActor @Sendable (VideoOffer, Hello, VideoSessionReceiver) -> Void
        public var ended: @MainActor @Sendable (VideoSessionReceiver.Summary) -> Void

        public init(
            started: @escaping @MainActor @Sendable (VideoOffer, Hello, VideoSessionReceiver) -> Void,
            ended: @escaping @MainActor @Sendable (VideoSessionReceiver.Summary) -> Void
        ) {
            self.started = started
            self.ended = ended
        }
    }

    /// The decoded frames, newest only, for the display link.
    public let frames = LatestFrame<DecodedVideo>()
    /// One session at a time.
    public let slot = SessionSlot()

    private let callbacks: Callbacks
    private let options: VideoSessionReceiver.Options
    private let lock = NSLock()
    private var listener: MessageListener?
    private var receivers: [ObjectIdentifier: VideoSessionReceiver] = [:]
    private let log = Log.logger("receiver")

    public init(options: VideoSessionReceiver.Options = .init(maximum: .iMacRetina4K), callbacks: Callbacks) {
        self.options = options
        self.callbacks = callbacks
    }

    /// Starts listening on the usual port (or any free one) and announcing `name`.
    /// - Returns: the port.
    public func start(name: String) async throws -> UInt16 {
        do {
            return try await start(listening: .init(port: TransportPolicy.defaultReceiverPort, advertise: true, serviceName: name, role: TransportPolicy.receiverRole))
        } catch {
            log.notice("Port \(TransportPolicy.defaultReceiverPort, privacy: .public) taken, using any: \(String(describing: error), privacy: .public)")
            return try await start(listening: .init(port: 0, advertise: true, serviceName: name, role: TransportPolicy.receiverRole))
        }
    }

    /// Starts listening with `options` (the tests: loopback, no Bonjour).
    /// - Returns: the port.
    public func start(listening options: MessageListener.Options) async throws -> UInt16 {
        let listener = try MessageListener(options: options)
        let bound = try await listener.start { [weak self] connection in self?.accept(connection) }
        lock.withLock { self.listener = listener }
        log.notice("Listening on port \(bound, privacy: .public) as \(options.serviceName ?? "-", privacy: .public)")
        return bound
    }

    /// Stops listening, refuses the senders still saying hello and ends the session.
    public func stop() {
        slot.close()
        let (listener, receivers) = lock.withLock { (self.listener, Array(self.receivers.values)) }
        listener?.cancel()
        receivers.forEach { $0.cancel() }
    }

    /// Ends the session on screen (Cmd+Q or the window closing).
    public func cancelSessions() {
        lock.withLock { Array(receivers.values) }.forEach { $0.cancel() }
    }

    private func accept(_ connection: MessageConnection) {
        let box = ReceiverBox()
        let callbacks = self.callbacks
        let frames = self.frames
        let receiver = VideoSessionReceiver(
            connection: connection,
            options: options,
            hello: { Hello.app(.listener) },
            // The slot itself, not `self?`: a nil from an optional chain would read as "admitted".
            admit: { [slot] _ in slot.claim() },
            onStart: { offer, peer in
                guard let receiver = box.receiver else { return }
                Task { @MainActor in callbacks.started(offer, peer, receiver) }
            },
            onDecoded: { decoded in frames.put(decoded) }
        )
        box.receiver = receiver
        lock.withLock { receivers[ObjectIdentifier(receiver)] = receiver }
        receiver.run { [weak self] summary in
            self?.ended(receiver, summary)
        }
    }

    private func ended(_ receiver: VideoSessionReceiver, _ summary: VideoSessionReceiver.Summary) {
        lock.withLock { receivers[ObjectIdentifier(receiver)] = nil }
        // Only the session that claimed the slot frees it: a refused sender was never greeted.
        guard summary.greeted else { return }
        // The last frame goes before the slot frees up, so the next session never loses its first.
        _ = frames.take()
        slot.release()
        let callbacks = self.callbacks
        Task { @MainActor in callbacks.ended(summary) }
    }
}

/// Lets the receiver's callbacks reach the receiver itself, created after them.
private final class ReceiverBox: @unchecked Sendable {
    weak var receiver: VideoSessionReceiver?
}
