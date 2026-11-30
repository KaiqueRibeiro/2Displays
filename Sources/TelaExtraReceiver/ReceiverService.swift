import Foundation
import TelaExtraKit

/// Listens, announces itself on Bonjour (`role=receiver`) and runs one session at a time.
///
/// Connecting by a Bonjour name opens several connections at once (Happy Eyeballs); only the one
/// that says hello with an acceptable offer becomes the session. A second sender is refused while
/// a session is on.
final class ReceiverService: @unchecked Sendable {
    struct Callbacks: Sendable {
        var started: @MainActor @Sendable (VideoOffer, Hello, VideoSessionReceiver) -> Void
        var ended: @MainActor @Sendable (VideoSessionReceiver.Summary) -> Void
    }

    /// The decoded frames, newest only, for the display link.
    let frames = LatestFrame<DecodedVideo>()

    private let callbacks: Callbacks
    private let lock = NSLock()
    private var listener: MessageListener?
    private var sessionActive = false
    private var receivers: [ObjectIdentifier: VideoSessionReceiver] = [:]
    private let log = Log.logger("receiver")

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    /// Starts listening on the usual port (or any free one) and announcing `name`.
    /// - Returns: the port.
    func start(name: String) async throws -> UInt16 {
        do {
            return try await listen(port: TransportPolicy.defaultReceiverPort, name: name)
        } catch {
            log.notice("Port \(TransportPolicy.defaultReceiverPort, privacy: .public) taken, using any: \(String(describing: error), privacy: .public)")
            return try await listen(port: 0, name: name)
        }
    }

    private func listen(port: UInt16, name: String) async throws -> UInt16 {
        let listener = try MessageListener(options: .init(port: port, advertise: true, serviceName: name, role: TransportPolicy.receiverRole))
        let bound = try await listener.start { [weak self] connection in self?.accept(connection) }
        lock.withLock { self.listener = listener }
        log.notice("Listening on port \(bound, privacy: .public) as \(name, privacy: .public)")
        return bound
    }

    func stop() {
        let (listener, receivers) = lock.withLock { (self.listener, Array(self.receivers.values)) }
        listener?.cancel()
        receivers.forEach { $0.cancel() }
    }

    /// Ends the session on screen (Cmd+Q or the window closing).
    func cancelSessions() {
        lock.withLock { Array(receivers.values) }.forEach { $0.cancel() }
    }

    private func accept(_ connection: MessageConnection) {
        let box = ReceiverBox()
        let callbacks = self.callbacks
        let receiver = VideoSessionReceiver(
            connection: connection,
            options: .init(maximum: .iMacRetina4K),
            hello: { Hello.app(.listener) },
            admit: { [weak self] _ in self?.claim() ?? "o receptor está encerrando" },
            onStart: { offer, peer in
                guard let receiver = box.receiver else { return }
                Task { @MainActor in callbacks.started(offer, peer, receiver) }
            },
            onDecoded: { [weak self] decoded in self?.frames.put(decoded) }
        )
        box.receiver = receiver
        lock.withLock { receivers[ObjectIdentifier(receiver)] = receiver }
        receiver.run { [weak self] summary in
            self?.ended(receiver, summary)
        }
    }

    /// nil: this sender gets the screen; otherwise why not.
    private func claim() -> String? {
        lock.withLock {
            if sessionActive { return "o iMac já está mostrando outra sessão" }
            sessionActive = true
            return nil
        }
    }

    private func ended(_ receiver: VideoSessionReceiver, _ summary: VideoSessionReceiver.Summary) {
        lock.withLock {
            receivers[ObjectIdentifier(receiver)] = nil
            if summary.greeted { sessionActive = false }
        }
        guard summary.greeted else { return }
        _ = frames.take()
        let callbacks = self.callbacks
        Task { @MainActor in callbacks.ended(summary) }
    }
}

/// Lets the receiver's callbacks reach the receiver itself, created after them.
private final class ReceiverBox: @unchecked Sendable {
    weak var receiver: VideoSessionReceiver?
}
