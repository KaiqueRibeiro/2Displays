import Foundation
import TwoDisplaysKit

/// The receiver app's service: listens, announces itself on Bonjour (`role=receiver`) and runs one
/// session at a time, only with the paired MacBook (#10).
///
/// - **Video listener:** TLS with the pairing key. A MacBook without the key never gets past the
///   handshake, so nothing of it is read. With no pairing yet, the key is random: the iMac is still
///   listed on the network (to pair), but no session can begin.
/// - **Pairing listener:** plain TCP, announced as "<name> (pareamento)" only while the owner opened
///   the window on the iMac (`openPairing`). A new pairing replaces the old one and restarts the
///   video listener with the new key.
///
/// Connecting by a Bonjour name opens several connections at once (Happy Eyeballs); only the one
/// that says hello with an acceptable offer becomes the session. A second sender is refused while
/// a session is on. Here, not in the app, so the end-to-end tests run this same code on loopback.
public final class ReceiverService: @unchecked Sendable {
    public struct Callbacks: Sendable {
        public var started: @MainActor @Sendable (VideoOffer, Hello, VideoSessionReceiver) -> Void
        public var ended: @MainActor @Sendable (VideoSessionReceiver.Summary) -> Void
        /// The pairing window opened (true) or closed (false).
        public var pairingWindow: @MainActor @Sendable (Bool) -> Void
        /// A MacBook began pairing: the code to show on the iMac, and who asked.
        public var pairingCode: @MainActor @Sendable (String, PairingIdentity) -> Void
        /// An attempt ended: the new pairing, or why not.
        public var pairingEnded: @MainActor @Sendable (Result<PairedPeer, PairingError>) -> Void
        /// The MacBook asked to show (true) or hide the overlay (#11).
        public var overlay: @MainActor @Sendable (Bool) -> Void

        public init(
            started: @escaping @MainActor @Sendable (VideoOffer, Hello, VideoSessionReceiver) -> Void,
            ended: @escaping @MainActor @Sendable (VideoSessionReceiver.Summary) -> Void,
            pairingWindow: @escaping @MainActor @Sendable (Bool) -> Void = { _ in },
            pairingCode: @escaping @MainActor @Sendable (String, PairingIdentity) -> Void = { _, _ in },
            pairingEnded: @escaping @MainActor @Sendable (Result<PairedPeer, PairingError>) -> Void = { _ in },
            overlay: @escaping @MainActor @Sendable (Bool) -> Void = { _ in }
        ) {
            self.started = started
            self.ended = ended
            self.pairingWindow = pairingWindow
            self.pairingCode = pairingCode
            self.pairingEnded = pairingEnded
            self.overlay = overlay
        }
    }

    /// The decoded frames, newest only, for the display link.
    public let frames = LatestFrame<DecodedVideo>()
    /// Lossless sessions (#19): every piece and check, in order, for the screen.
    public let lossless = LosslessInbox()
    /// One session at a time.
    public let slot = SessionSlot()
    /// When a new pairing is taken.
    public let window: PairingWindow

    private let callbacks: Callbacks
    private let options: VideoSessionReceiver.Options
    private let store: PairingStore
    private let lock = NSLock()
    private var name = "iMac"
    private var cachedID: String?
    private var listener: MessageListener?
    /// The video listener's options with its bound port, to restart it with a new key.
    private var listenOptions: MessageListener.Options?
    private var pairingListener: MessageListener?
    private var pairingTimer: DispatchWorkItem?
    private var receivers: [ObjectIdentifier: VideoSessionReceiver] = [:]
    private var responders: [ObjectIdentifier: PairingResponder] = [:]
    private let log = Log.logger("receiver")

    public init(
        options: VideoSessionReceiver.Options = .init(maximum: .iMacRetina4K), store: PairingStore,
        window: PairingWindow = PairingWindow(), callbacks: Callbacks
    ) {
        self.options = options
        self.store = store
        self.window = window
        self.callbacks = callbacks
    }

    /// This iMac's identifier, announced on Bonjour.
    public func deviceID() throws -> String {
        if let id = lock.withLock({ cachedID }) { return id }
        let id = try store.deviceID()
        lock.withLock { cachedID = id }
        return id
    }

    /// The MacBook this iMac takes sessions from.
    public func pairedPeer() throws -> PairedPeer? {
        try store.pairedPeer()
    }

    // MARK: - Video listener

    /// Starts listening on the usual port (or any free one) and announcing `name`.
    /// - Returns: the port.
    public func start(name: String) async throws -> UInt16 {
        lock.withLock { self.name = name }
        let options = MessageListener.Options(port: TransportPolicy.defaultReceiverPort, advertise: true, serviceName: name, role: TransportPolicy.receiverRole)
        do {
            return try await start(listening: options)
        } catch {
            log.notice("Port \(TransportPolicy.defaultReceiverPort, privacy: .public) taken, using any: \(String(describing: error), privacy: .public)")
            var any = options
            any.port = 0
            return try await start(listening: any)
        }
    }

    /// Starts listening with `options` (the tests: loopback, no Bonjour), always with TLS and the
    /// current pairing key.
    /// - Returns: the port.
    public func start(listening options: MessageListener.Options) async throws -> UInt16 {
        var options = options
        options.security = try videoSecurity()
        options.txt[TransportPolicy.deviceKey] = try deviceID()
        let listener = try MessageListener(options: options)
        let bound = try await listener.start { [weak self] connection in self?.accept(connection) }
        var remembered = options
        remembered.port = bound
        lock.withLock {
            self.listener = listener
            listenOptions = remembered
        }
        log.notice("Listening on port \(bound, privacy: .public) as \(options.serviceName ?? "-", privacy: .public)")
        return bound
    }

    /// TLS with the paired MacBook's key. With no pairing, a random key nobody has.
    func videoSecurity() throws -> TransportSecurity {
        if let peer = try store.pairedPeer() {
            return .preSharedKey(PreSharedKey(identity: peer.id, key: peer.key))
        }
        return .preSharedKey(PreSharedKey(identity: "sem-pareamento", key: PairingCrypto.nonce()))
    }

    /// After a pairing: the video listener again with the new key, on the same port if it is free
    /// (connections that just closed can still hold it), otherwise on another one. Bonjour announces
    /// whichever, and the sender finds the iMac by name.
    private func restartVideoListener() async {
        let (old, options) = lock.withLock { (listener, listenOptions) }
        guard let options else { return }
        old?.cancel()
        // The old announcement leaves Bonjour before the new one, with the same name, comes in.
        try? await Task.sleep(for: .milliseconds(300))
        do {
            _ = try await start(listening: options)
        } catch {
            log.error("Video listener not restarted on its port: \(String(describing: error), privacy: .public)")
            var any = options
            any.port = 0
            _ = try? await start(listening: any)
        }
    }

    /// The port of the video listener (it can change when it restarts after a pairing).
    public var port: UInt16? {
        lock.withLock { listenOptions?.port }
    }

    public func stop() {
        slot.close()
        closePairing()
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
        let lossless = self.lossless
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
            onOverlay: { show in Task { @MainActor in callbacks.overlay(show) } },
            onTiles: { tiles in
                // The screen fell behind and the inbox gave up: the whole picture again.
                if !lossless.put(.tiles(tiles)) { box.receiver?.requestRefresh() }
            },
            onVerify: { request, reply in lossless.put(.verify(request, reply: reply)) },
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
        _ = lossless.takeAll()
        slot.release()
        let callbacks = self.callbacks
        Task { @MainActor in callbacks.ended(summary) }
    }

    // MARK: - Pairing

    /// Opens the pairing for two minutes and announces it on Bonjour (the app, when the owner presses P).
    /// - Returns: the pairing listener's port.
    public func openPairing() async throws -> UInt16 {
        let name = lock.withLock { self.name }
        return try await openPairing(listening: .init(port: 0, advertise: true, serviceName: "\(name) (pareamento)", role: TransportPolicy.pairingRole))
    }

    /// The same with `options` (the tests: loopback, no Bonjour).
    public func openPairing(listening options: MessageListener.Options, duration: Double = PairingWindow.duration) async throws -> UInt16 {
        closePairing(notify: false)
        var options = options
        options.security = .plain
        options.txt[TransportPolicy.deviceKey] = try deviceID()
        let listener = try MessageListener(options: options)
        let port = try await listener.start { [weak self] connection in self?.acceptPairing(connection) }
        window.open(duration: duration)
        let timer = DispatchWorkItem { [weak self] in self?.closePairing() }
        lock.withLock {
            pairingListener = listener
            pairingTimer = timer
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + duration, execute: timer)
        log.notice("Pairing open for \(Int(duration), privacy: .public) s")
        let callbacks = self.callbacks
        Task { @MainActor in callbacks.pairingWindow(true) }
        return port
    }

    public func closePairing() {
        closePairing(notify: true)
    }

    private func closePairing(notify: Bool) {
        window.close()
        let (listener, timer) = lock.withLock { () -> (MessageListener?, DispatchWorkItem?) in
            defer {
                pairingListener = nil
                pairingTimer = nil
            }
            return (pairingListener, pairingTimer)
        }
        timer?.cancel()
        listener?.cancel()
        guard notify, listener != nil else { return }
        let callbacks = self.callbacks
        Task { @MainActor in callbacks.pairingWindow(false) }
    }

    private func acceptPairing(_ connection: MessageConnection) {
        let identity: PairingIdentity
        do {
            identity = PairingIdentity(id: try deviceID(), name: lock.withLock { name })
        } catch {
            log.error("No device identifier: \(String(describing: error), privacy: .public)")
            connection.cancel()
            return
        }
        let callbacks = self.callbacks
        let responder = PairingResponder(
            connection: connection, identity: identity, window: window, store: store,
            // The video listener comes back with the new key before the MacBook hears "done", so
            // it can connect at once.
            beforeDone: { [weak self] _ in await self?.restartVideoListener() }
        ) { pairingCode, sender in
            Task { @MainActor in callbacks.pairingCode(pairingCode, sender) }
        }
        lock.withLock { responders[ObjectIdentifier(responder)] = responder }
        Task { [weak self] in
            let outcome = await responder.run()
            await self?.pairingFinished(responder, outcome)
        }
    }

    private func pairingFinished(_ responder: PairingResponder, _ outcome: PairingResponder.Outcome) async {
        lock.withLock { responders[ObjectIdentifier(responder)] = nil }
        let callbacks = self.callbacks
        switch outcome {
        case .ignored(let error):
            log.info("Pairing connection ignored: \(error.description, privacy: .public)")
        case .failed(let error):
            log.notice("Pairing failed: \(error.description, privacy: .public)")
            if !window.canTryAgain { closePairing() }
            Task { @MainActor in callbacks.pairingEnded(.failure(error)) }
        case .paired(let peer):
            // The video listener already restarted with the new key (before "done").
            log.notice("Paired with \(peer.name, privacy: .public)")
            closePairing()
            Task { @MainActor in callbacks.pairingEnded(.success(peer)) }
        }
    }
}

/// Lets the receiver's callbacks reach the receiver itself, created after them.
private final class ReceiverBox: @unchecked Sendable {
    weak var receiver: VideoSessionReceiver?
}
