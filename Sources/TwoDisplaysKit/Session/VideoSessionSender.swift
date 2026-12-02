import CoreVideo
import Foundation

/// The sender side of the apps' video session: each captured frame goes to the encoder without
/// waiting for the previous one, or is dropped before it when the encoder or the network falls
/// behind (`DropPolicy`). Encoded frames leave at once, in order. The receiver's key frame requests
/// are honored on the next frame.
///
/// In the lossless mode (#19) there is no encoder: each frame's changed pieces go as they are,
/// compressed without loss (`LosslessEncoder`). No piece is ever dropped: when the network falls
/// behind, the frames wait in a mailbox that keeps only the newest (with every frame's rects),
/// and the next update brings the receiver straight to it. Once the screen is still, the whole
/// screen is swept once and its hashes go to the receiver, which checks its own picture.
///
/// Pings run all along, for the clock offset (the receiver reports its times on its own clock)
/// and to notice a dead link.
public final class VideoSessionSender: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var encoder: EncoderConfiguration
        public var drop: DropPolicy
        public var pingInterval: Double
        /// No pong for this long ends the session.
        public var responseTimeout: Double
        /// For the connection and the receiver's hello.
        public var connectTimeout: Double
        public var snapshotInterval: Double
        public var mode: SessionMode
        /// The lossless grid (#18: 64 px).
        public var cell: Int
        /// Lossless: no new update while more than this is unconfirmed (about 10 ms of a calm Wi-Fi).
        public var losslessBudgetBytes: Int
        /// Lossless: the screen counts as still after this long without a frame (s).
        public var quietDelay: Double
        /// Lossless: the check of the receiver's picture, after this long still (s).
        public var verifyDelay: Double

        public init(
            encoder: EncoderConfiguration = .phase1, drop: DropPolicy = DropPolicy(), pingInterval: Double = 0.1, responseTimeout: Double = 5,
            connectTimeout: Double = 10, snapshotInterval: Double = 1, mode: SessionMode = .video, cell: Int = 64,
            losslessBudgetBytes: Int = 1 << 20, quietDelay: Double = 0.15, verifyDelay: Double = 1
        ) {
            self.encoder = encoder
            self.drop = drop
            self.pingInterval = pingInterval
            self.responseTimeout = responseTimeout
            self.connectTimeout = connectTimeout
            self.snapshotInterval = snapshotInterval
            self.mode = mode
            self.cell = cell
            self.losslessBudgetBytes = losslessBudgetBytes
            self.quietDelay = quietDelay
            self.verifyDelay = verifyDelay
        }
    }

    private enum State {
        case idle
        case waitingForReceiver
        case running
        case ended
    }

    private enum Plan {
        case ignore
        case drop(DropPolicy.Reason)
        case encode(sequence: UInt32, keyFrame: Bool)
    }

    public let configuration: Configuration
    public let offer: VideoOffer
    public var encoderInfo: EncoderInfo? { encoder?.info }

    private let connection: MessageConnection
    private let hello: Hello
    /// Video only.
    private let encoder: VideoEncoder?
    /// Lossless only; touched only on `losslessQueue`.
    private let lossless: LosslessEncoder?
    private let losslessQueue = DispatchQueue(label: "local.2displays.session.lossless", qos: .userInteractive)
    private let recorder: SessionRecorder
    private let timerQueue = DispatchQueue(label: "local.2displays.session.sender", qos: .userInteractive)
    private let log = Log.logger("session")

    // Touched under `lock`.
    private let lock = NSLock()
    private var state = State.idle
    private var helloWaiter: CheckedContinuation<Hello, Error>?
    private var clock = ClockTracker()
    private var lastPongAt = MonotonicClock.now()
    private var forceKeyFrame = true
    private var framesInEncoder = 0
    /// Frames sent and not confirmed by the receiver yet (`FrameAck`), oldest first.
    private var unacknowledged: [(sequence: UInt32, bytes: Int)] = []
    private var unacknowledgedBytes = 0
    private var nextSequence: UInt32 = 0
    private var pingSequence: UInt32 = 0
    private var timers: [DispatchSourceTimer] = []
    private var source: (any VideoFrameSource)?
    private var onSnapshot: (@Sendable (SessionSnapshot) -> Void)?
    private var onEnd: (@Sendable (SessionSummary) -> Void)?
    private var wrongSizeReported = false
    /// "Wi-Fi (en0)": sent with the numbers of each second, for the iMac's overlay.
    private var interfaceLabel: String?
    /// The rects of each frame and their check (#18). Only on the source's queue.
    private let auditor = DamageAuditor()

    // Lossless (#19), under `lock`: the newest frame not sent yet and every frame's rects since.
    private var mailboxFrame: CapturedFrame?
    private var mailboxDamage: [FrameDamage?] = []
    private var losslessScheduled = false
    /// The newest frame, kept for the sweep once the screen is still.
    private var lastFrame: CapturedFrame?
    private var lastFrameAt: UInt64 = 0
    private var sweptSinceLastFrame = false
    private var waitingForBudget = false
    private var lastSentSequence: UInt32?
    private var lastVerifiedSequence: UInt32?

    /// - Parameter hello: the sender's hello; the offer is filled in from the configuration.
    public init(configuration: Configuration, connection: MessageConnection, hello: Hello) throws {
        self.configuration = configuration
        self.connection = connection
        var offer = VideoOffer(configuration.encoder)
        switch configuration.mode {
        case .video:
            encoder = try VideoEncoder(configuration: configuration.encoder)
            lossless = nil
        case .lossless:
            encoder = nil
            lossless = LosslessEncoder(width: configuration.encoder.width, height: configuration.encoder.height, cell: configuration.cell)
            offer.mode = .lossless
            offer.cell = configuration.cell
        }
        self.offer = offer
        var hello = hello
        hello.video = offer
        self.hello = hello
        var summary = SessionSummary(
            version: TwoDisplays.version, startedAt: ISO8601DateFormatter().string(from: Date()),
            offer: offer, encoder: configuration.encoder, encoderInfo: encoder?.info, drop: configuration.drop, sender: hello
        )
        summary.mode = configuration.mode
        recorder = SessionRecorder(summary: summary)
    }

    /// Connects, exchanges hellos and, once the receiver accepted the offer, starts the source.
    /// From then on the session runs until `stop()` or until the connection ends; `onEnd` runs once
    /// either way (also when this throws after connecting).
    /// - Returns: the receiver's hello.
    @discardableResult
    public func start(
        source: any VideoFrameSource,
        onSnapshot: @escaping @Sendable (SessionSnapshot) -> Void = { _ in },
        onEnd: @escaping @Sendable (SessionSummary) -> Void = { _ in }
    ) async throws -> Hello {
        lock.withLock {
            self.onSnapshot = onSnapshot
            self.onEnd = onEnd
        }
        let reply: Hello
        do {
            reply = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Hello, Error>) in
                let started = lock.withLock { () -> Bool in
                    guard state == .idle else { return false }
                    helloWaiter = continuation
                    state = .waitingForReceiver
                    return true
                }
                guard started else {
                    return continuation.resume(throwing: SessionError.unexpected("a sessão já começou"))
                }
                connection.start { [self] event in handle(event) }
                timerQueue.asyncAfter(deadline: .now() + configuration.connectTimeout) { [weak self] in
                    self?.resumeWaiter(.failure(SessionError.timeout("a apresentação do receptor em \(Int(self?.configuration.connectTimeout ?? 0)) s")))
                }
            }
        } catch {
            end(String(describing: error))
            throw error
        }
        recorder.set { $0.receiver = reply }
        guard reply.video == offer else {
            // A receiver from before 0.9.0 echoes the offer without the lossless fields.
            let olderReceiver = reply.refusal == nil && offer.sessionMode == .lossless && offer.matchesIgnoringLossless(reply.video)
            let reason = olderReceiver
                ? "o receptor é de uma versão sem o modo sem perdas (\(reply.probeVersion)): instale a mesma versão nos dois Macs"
                : reply.refusal ?? "o receptor não aceitou o vídeo proposto"
            end("recusado: \(reason)")
            throw SessionError.refused(reason)
        }

        let running = lock.withLock { () -> Bool in
            guard state == .waitingForReceiver else { return false }
            state = .running
            self.source = source
            lastPongAt = MonotonicClock.now()
            return true
        }
        guard running else { throw SessionError.unexpected("a sessão terminou antes de começar") }
        startTimers()
        do {
            try await source.start { [weak self] frame in self?.handle(frame) }
        } catch {
            end("a captura não começou: \(error)")
            throw error
        }
        log.notice("Session started: \(self.offer.width, privacy: .public)×\(self.offer.height, privacy: .public)")
        return reply
    }

    /// Ends the session from this side and waits until the source stopped.
    public func stop(reason: String = "encerrada no MacBook") async {
        let source = lock.withLock { self.source }
        end(reason)
        await source?.stop()
    }

    public var isRunning: Bool { lock.withLock { state == .running } }

    /// "cabo (en7)", "Wi-Fi (en0)": the interface the connection went through, once it is ready (#25).
    public var interface: String? { lock.withLock { interfaceLabel } }

    // MARK: - Frames

    /// Bytes sent and not confirmed by the receiver yet: the frames on the network, in the kernel's
    /// TCP buffers and in Network.framework's. (`bytesInFlight` alone only sees the last of them.)
    public var queuedBytes: Int { lock.withLock { unacknowledgedBytes } }

    private func handle(_ frame: CapturedFrame) {
        if lossless != nil { return handleLossless(frame) }
        let plan = lock.withLock { () -> (Plan, Int) in
            let queued = unacknowledgedBytes
            guard state == .running else { return (.ignore, queued) }
            if CVPixelBufferGetWidth(frame.buffer) != offer.width || CVPixelBufferGetHeight(frame.buffer) != offer.height {
                return (.ignore, queued)
            }
            switch configuration.drop.decide(framesInEncoder: framesInEncoder, queuedBytes: queued, megabits: configuration.encoder.megabits) {
            case .drop(let reason):
                return (.drop(reason), queued)
            case .encode:
                framesInEncoder += 1
                let plan = Plan.encode(sequence: nextSequence, keyFrame: forceKeyFrame)
                nextSequence &+= 1
                forceKeyFrame = false
                return (plan, queued)
            }
        }
        let queued = plan.1
        switch plan.0 {
        case .ignore:
            if isRunning { reportWrongSize(frame.buffer) }
            return
        case .drop(let reason):
            recorder.captured()
            recorder.queued(queued)
            recorder.dropped(reason)
            observeDamage(frame)
        case .encode(let sequence, let keyFrame):
            recorder.captured()
            recorder.queued(queued)
            let captureTime = frame.captureTime
            encoder?.submit(PixelBufferBox(frame.buffer), sequence: sequence, forceKeyFrame: keyFrame) { [weak self] result in
                self?.encoded(result, sequence: sequence, captureTime: captureTime)
            }
            // After the encoder has it: the occasional byte comparison never delays a frame.
            observeDamage(frame)
        }
    }

    private func observeDamage(_ frame: CapturedFrame) {
        if let damage = auditor.observe(frame) { recorder.damaged(damage) }
    }

    // MARK: - Lossless (#19)

    /// On the source's queue: the frame goes to the mailbox, which keeps only the newest (and the
    /// rects of every frame), and the lossless queue picks it up when it can.
    private func handleLossless(_ frame: CapturedFrame) {
        let outcome = lock.withLock { () -> (accepted: Bool, replaced: Bool)? in
            guard state == .running else { return nil }
            guard CVPixelBufferGetWidth(frame.buffer) == offer.width, CVPixelBufferGetHeight(frame.buffer) == offer.height,
                  CVPixelBufferGetPixelFormatType(frame.buffer) == kCVPixelFormatType_32BGRA
            else { return (false, false) }
            let replaced = mailboxFrame != nil
            mailboxFrame = frame
            mailboxDamage.append(frame.damage)
            lastFrame = frame
            lastFrameAt = MonotonicClock.now()
            sweptSinceLastFrame = false
            return (true, replaced)
        }
        guard let outcome else { return }
        guard outcome.accepted else {
            let first = lock.withLock { () -> Bool in
                defer { wrongSizeReported = true }
                return !wrongSizeReported
            }
            if first {
                recorder.encodeFailed("a captura entregou \(CVPixelBufferGetWidth(frame.buffer))×\(CVPixelBufferGetHeight(frame.buffer)) em outro formato; o sem perdas precisa de BGRA \(offer.width)×\(offer.height): quadros ignorados")
            }
            return
        }
        recorder.captured()
        // The frame it replaced in the mailbox was never sent: counted as dropped for the network,
        // but nothing is lost (its rects stay, and the next update brings the newest picture).
        if outcome.replaced { recorder.dropped(.networkBacklog) }
        observeDamage(frame)
        scheduleLossless()
    }

    private func scheduleLossless() {
        let schedule = lock.withLock { () -> Bool in
            guard !losslessScheduled, state == .running else { return false }
            losslessScheduled = true
            return true
        }
        if schedule { losslessQueue.async { [weak self] in self?.runLossless() } }
    }

    /// On the lossless queue: the newest frame, if the network has room for it.
    private func runLossless() {
        guard let lossless else { return }
        let taken = lock.withLock { () -> (frame: CapturedFrame?, damage: [FrameDamage?], fits: Bool) in
            losslessScheduled = false
            let fits = unacknowledgedBytes <= configuration.losslessBudgetBytes
            waitingForBudget = !fits && (mailboxFrame != nil)
            guard fits else { return (nil, [], false) }
            defer {
                mailboxFrame = nil
                mailboxDamage = []
            }
            return (mailboxFrame, mailboxDamage, true)
        }
        guard taken.fits, let frame = taken.frame else { return }
        for damage in taken.damage { lossless.note(damage) }
        sendLossless(from: frame, sweep: true)
    }

    /// Compares, compresses and sends the pieces that bring the receiver to `frame`.
    private func sendLossless(from frame: CapturedFrame, sweep: Bool) {
        guard let lossless, isRunning else { return }
        let (messages, _) = lossless.update(from: frame.buffer, sweep: sweep)
        guard !messages.isEmpty else { return }
        // From the capture to the pieces ready to go (the lossless "encoding").
        let built = MonotonicClock.milliseconds(from: frame.captureTime, to: MonotonicClock.now())
        for (index, tiles) in messages.enumerated() {
            let update = lock.withLock { () -> TileUpdate? in
                guard state == .running else { return nil }
                let update = TileUpdate(sequence: nextSequence, captureTime: frame.captureTime, flags: index == messages.count - 1 ? .last : [], tiles: tiles)
                nextSequence &+= 1
                let bytes = update.payloadSize
                unacknowledged.append((update.sequence, bytes))
                unacknowledgedBytes += bytes
                lastSentSequence = update.sequence
                return update
            }
            guard let update else { return }
            recorder.queued(queuedBytes)
            connection.send(.tileUpdate(update))
            recorder.sent(bytes: update.payloadSize, captureToEncoded: built, keyFrame: false)
        }
    }

    /// On the lossless queue, every 50 ms: once the screen is still, sweep it all once; once it has
    /// been still for a while and everything arrived, check the receiver's picture.
    private func losslessTick() {
        guard let lossless else { return }
        let now = MonotonicClock.now()
        let (frame, sweep, verify) = lock.withLock { () -> (CapturedFrame?, Bool, Bool) in
            let still = lastFrame == nil ? 0 : MonotonicClock.milliseconds(from: lastFrameAt, to: now) / 1000
            let sweep = lastFrame != nil && still >= configuration.quietDelay && !sweptSinceLastFrame && mailboxFrame == nil
            if sweep { sweptSinceLastFrame = true }
            let verify = still >= configuration.verifyDelay && unacknowledged.isEmpty && mailboxFrame == nil
                && lastSentSequence != nil && lastSentSequence != lastVerifiedSequence
            if verify { lastVerifiedSequence = lastSentSequence }
            return (lastFrame, sweep, verify)
        }
        // A frame waiting for room in the network: try again.
        if lock.withLock({ waitingForBudget }) { runLossless() }
        if sweep, let frame {
            lossless.markAllCandidates()
            sendLossless(from: frame, sweep: false)
        }
        if verify, lossless.isComplete, let sequence = lock.withLock({ lastSentSequence }) {
            connection.send(.verify(VerifyRequest(sequence: sequence, cell: lossless.grid.cell, hashes: lossless.hashes())))
            recorder.verifySent()
        }
    }

    private func encoded(_ result: Result<EncodedFrame, Error>, sequence: UInt32, captureTime: UInt64) {
        let running = lock.withLock { () -> Bool in
            framesInEncoder -= 1
            if case .failure = result { forceKeyFrame = true }
            return state == .running
        }
        switch result {
        case .success(let encoded):
            guard running else { return }
            let frame = VideoFrame(
                codec: offer.codec, flags: encoded.isKeyFrame ? .keyFrame : [], sequence: sequence, captureTime: captureTime,
                rect: TileRect(x: 0, y: 0, width: offer.width, height: offer.height),
                parameterSets: encoded.parameterSets, nalUnits: encoded.nalUnits
            )
            let bytes = encoded.nalUnits.count + encoded.parameterSets.reduce(0) { $0 + $1.count }
            lock.withLock {
                unacknowledged.append((sequence, bytes))
                unacknowledgedBytes += bytes
            }
            connection.send(.videoFrame(frame))
            let toEncoded = MonotonicClock.milliseconds(from: captureTime, to: encoded.submittedAt) + encoded.encodeMilliseconds
            recorder.sent(bytes: bytes, captureToEncoded: toEncoded, keyFrame: encoded.isKeyFrame)
        case .failure(let error):
            // The next frame is a key frame, so the receiver never decodes against a missing reference.
            recorder.encodeFailed("quadro \(sequence): \(error)")
        }
    }

    private func reportWrongSize(_ buffer: CVPixelBuffer) {
        let first = lock.withLock { () -> Bool in
            defer { wrongSizeReported = true }
            return !wrongSizeReported
        }
        if first {
            recorder.encodeFailed("a captura entregou \(CVPixelBufferGetWidth(buffer))×\(CVPixelBufferGetHeight(buffer)), combinado \(offer.width)×\(offer.height): quadros ignorados")
        }
    }

    // MARK: - Connection

    private func handle(_ event: ConnectionEvent) {
        switch event {
        case .ready(let path):
            recorder.set { $0.path = path }
            lock.withLock { interfaceLabel = path.label }
            connection.send(.hello(hello))
        case .message(.hello(let reply), _):
            resumeWaiter(.success(reply))
        case .message(.pong(let pong), let arrivedAt):
            lock.withLock {
                clock.add(ClockSample(pong: pong, receivedAt: arrivedAt))
                lastPongAt = arrivedAt
            }
        case .message(.stats(let report), _) where report.phase == .session:
            recorder.received(report, clock: lock.withLock { clock.estimate })
        case .message(.frameAck(let ack), _):
            // Everything up to this frame arrived (one connection: in order).
            let retry = lock.withLock { () -> Bool in
                while let first = unacknowledged.first, first.sequence <= ack.sequence {
                    unacknowledged.removeFirst()
                    unacknowledgedBytes -= first.bytes
                }
                return waitingForBudget && unacknowledgedBytes <= configuration.losslessBudgetBytes
            }
            // Lossless: a frame waited for room in the network.
            if retry { scheduleLossless() }
        case .message(.keyframeRequest, _):
            lock.withLock { forceKeyFrame = true }
            recorder.keyframeRequested()
            // Lossless: the receiver lost its picture; everything goes again.
            if let lossless {
                losslessQueue.async { [weak self] in
                    lossless.invalidate()
                    if let frame = self?.lock.withLock({ self?.lastFrame }) { self?.sendLossless(from: frame, sweep: false) }
                }
            }
        case .message(.verifyResult(let result), _):
            recorder.verified(result)
        case .message:
            break
        case .closed(let error):
            let reason = error.map { String(describing: $0) } ?? "conexão encerrada"
            resumeWaiter(.failure(error ?? ConnectionError.peerClosed))
            end(reason)
        }
    }

    private func resumeWaiter(_ result: Result<Hello, Error>) {
        let waiter = lock.withLock { () -> CheckedContinuation<Hello, Error>? in
            defer { helloWaiter = nil }
            return helloWaiter
        }
        waiter?.resume(with: result)
    }

    private func startTimers() {
        let ping = DispatchSource.makeTimerSource(queue: timerQueue)
        ping.schedule(deadline: .now(), repeating: configuration.pingInterval)
        ping.setEventHandler { [weak self] in self?.pingTick() }
        let snapshot = DispatchSource.makeTimerSource(queue: timerQueue)
        snapshot.schedule(deadline: .now() + configuration.snapshotInterval, repeating: configuration.snapshotInterval)
        snapshot.setEventHandler { [weak self] in self?.snapshotTick() }
        var all = [ping, snapshot]
        if lossless != nil {
            let quiet = DispatchSource.makeTimerSource(queue: losslessQueue)
            quiet.schedule(deadline: .now() + 0.05, repeating: 0.05)
            quiet.setEventHandler { [weak self] in self?.losslessTick() }
            all.append(quiet)
        }
        let keep = lock.withLock { () -> Bool in
            guard state == .running else { return false }
            timers = all
            return true
        }
        guard keep else { return }
        all.forEach { $0.resume() }
    }

    private func pingTick() {
        let (sequence, silent) = lock.withLock { () -> (UInt32, Double) in
            defer { pingSequence &+= 1 }
            return (pingSequence, MonotonicClock.milliseconds(from: lastPongAt, to: MonotonicClock.now()) / 1000)
        }
        if silent > configuration.responseTimeout {
            end(String(describing: SessionError.timeout("nenhum pong do receptor em \(Int(configuration.responseTimeout)) s")))
            return
        }
        connection.send(.ping(Ping(sequence: sequence, sentAt: MonotonicClock.now())))
    }

    private func snapshotTick() {
        let (estimate, handler, interface) = lock.withLock { (clock.estimate, onSnapshot, interfaceLabel) }
        let snapshot = recorder.snapshot(queuedBytes: queuedBytes, clock: estimate)
        handler?(snapshot)
        // The same numbers for the iMac's overlay (#11), without the screen's changes, which only
        // the session summary keeps (#18). Numbers the iMac would refuse are not sent: the
        // overlay misses a second instead of the session closing (#19).
        if let stats = SenderStats.shareable(snapshot, interface: interface) {
            connection.send(.senderStats(stats))
        } else {
            log.error("Overlay numbers of this second not sent: out of range")
        }
    }

    /// Shows or hides the overlay on the receiver (the checkbox in the sender's window, #11).
    public func setOverlay(_ show: Bool) {
        guard isRunning else { return }
        connection.send(.overlay(OverlayCommand(show: show)))
    }

    /// Ends once: timers, connection, source; then `onEnd` with the summary.
    private func end(_ reason: String) {
        let ending = lock.withLock { () -> (source: (any VideoFrameSource)?, timers: [DispatchSourceTimer], onEnd: (@Sendable (SessionSummary) -> Void)?, clock: ClockSync.Estimate?)? in
            guard state != .ended else { return nil }
            state = .ended
            defer {
                timers = []
                onSnapshot = nil
                onEnd = nil
                mailboxFrame = nil
                mailboxDamage = []
                lastFrame = nil
            }
            return (source, timers, onEnd, clock.estimate)
        }
        guard let ending else { return }
        ending.timers.forEach { $0.cancel() }
        connection.cancel()
        if let source = ending.source {
            Task { await source.stop() }
        }
        log.notice("Session ended: \(reason, privacy: .public)")
        ending.onEnd?(recorder.finish(reason: reason, clock: ending.clock))
    }
}
