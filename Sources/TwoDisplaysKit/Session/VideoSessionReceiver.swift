import Foundation

/// A decoded frame on its way to the screen.
public struct DecodedVideo: Sendable {
    public var sequence: UInt32
    /// When the sender captured it (sender clock).
    public var captureTime: UInt64
    public var image: PixelBufferBox
    public var decodedAt: UInt64
}

/// The receiver side of the apps' video session.
///
/// - The sender's hello must carry an offer this receiver can show; anything else is refused.
/// - Every frame is checked against the offer before anything is decoded: a frame outside it,
///   video before the hello, or parameter sets for a larger picture close the connection.
/// - Every frame is decoded (a P-frame needs the previous one); on a decode error it asks for a
///   key frame and skips until one comes. Which frame reaches the screen is the caller's business
///   (`LatestFrame`), which reports it back with `markDisplayed`.
/// - Every `reportInterval` it sends the arrival, decode and display times of the frames settled
///   since the last report (on its own clock; the sender converts them).
public final class VideoSessionReceiver: @unchecked Sendable {
    public struct Options: Sendable {
        /// The largest picture this receiver accepts: its screen in pixels.
        public var maximum: PixelSize
        public var requireHardware: Bool
        /// Half the sender's one-second interval, so every second of the session log gets a report
        /// (with both at one second, the two timers drift apart and some seconds get none).
        public var reportInterval: Double
        /// A frame not displayed after this long is reported without a display time.
        public var displayDeadline: Double
        /// For the tests: asks for a key frame right after decoding this sequence.
        public var requestKeyframeAfter: UInt32?

        public init(maximum: PixelSize = .iMacRetina4K, requireHardware: Bool = true, reportInterval: Double = 0.5, displayDeadline: Double = 0.5, requestKeyframeAfter: UInt32? = nil) {
            self.maximum = maximum
            self.requireHardware = requireHardware
            self.reportInterval = reportInterval
            self.displayDeadline = displayDeadline
            self.requestKeyframeAfter = requestKeyframeAfter
        }
    }

    public struct Summary: Sendable {
        /// The sender's hello was accepted: this was a session, not a stray connection.
        public var greeted = false
        public var offer: VideoOffer?
        public var sender: Hello?
        public var path: PathInfo?
        /// Why it ended: a refusal, a violation or the network. nil: closed normally, by either side.
        public var error: String?
        public var framesDecoded = 0
        public var framesDisplayed = 0
        public var keyframeRequests = 0
        public var errors: [String] = []
    }

    /// Most arrivals waiting for their report (a stalled display must not grow memory).
    static let maxPending = 2000

    private let connection: MessageConnection
    private let options: Options
    private let makeHello: @Sendable () -> Hello
    private let admit: @Sendable (Hello) -> String?
    private let onStart: @Sendable (VideoOffer, Hello) -> Void
    private let onDecoded: @Sendable (DecodedVideo) -> Void
    private let onTiles: @Sendable (DecodedTiles) -> Void
    private let onVerify: @Sendable (VerifyRequest, @escaping @Sendable (VerifyResult) -> Void) -> Void
    private let losslessDecoder = LosslessDecoder()
    private let decodeQueue = DispatchQueue(label: "local.2displays.session.decode", qos: .userInteractive)
    private let log = Log.logger("session")

    // Touched only on the connection's queue.
    private var offer: VideoOffer?
    private var stopped = false
    private var reportTimer: DispatchSourceTimer?

    // Touched only on `decodeQueue`.
    private var decoder: VideoDecoder?
    private var waitingForKeyFrame = true
    private var intervalDecodeTimes: [Double] = []
    private var intervalErrors: [String] = []
    private var intervalDecoded = 0
    private var intervalKeyframeRequests = 0
    private var intervalMessages = 0
    private var intervalBytes = 0
    private var usingHardware: Bool?

    // Touched under `lock`.
    private let lock = NSLock()
    private var summary = Summary()
    private var pending: [UInt32: ReceiverReport.Arrival] = [:]
    /// The sender's numbers of the last five seconds, for the overlay (#11).
    private var senderHistory: [SenderStats] = []

    // The overlay's own measurements (#11); thread-safe.
    private let received = StatsWindow()
    private let decoded = StatsWindow()
    private let displayed = StatsWindow()
    private let onOverlay: @Sendable (Bool) -> Void

    /// - Parameters:
    ///   - hello: this receiver's hello (the offer or the refusal is filled in).
    ///   - admit: nil to accept the sender, or why not (another session is on, for example).
    ///   - onStart: the session was accepted (on the connection's queue).
    ///   - onOverlay: the sender asked to show (true) or hide the overlay.
    ///   - onTiles: each lossless message, decompressed, in order (on the decode queue, #19). Each
    ///     must be applied: the next ones build on it.
    ///   - onVerify: the sender's check of a still screen, after every message before it was
    ///     handed to `onTiles`; answer with the screen's hashes compared (any queue).
    ///   - onDecoded: each decoded video frame (on the decode queue).
    public init(
        connection: MessageConnection,
        options: Options = Options(),
        hello: @escaping @Sendable () -> Hello,
        admit: @escaping @Sendable (Hello) -> String? = { _ in nil },
        onStart: @escaping @Sendable (VideoOffer, Hello) -> Void = { _, _ in },
        onOverlay: @escaping @Sendable (Bool) -> Void = { _ in },
        onTiles: @escaping @Sendable (DecodedTiles) -> Void = { _ in },
        onVerify: @escaping @Sendable (VerifyRequest, @escaping @Sendable (VerifyResult) -> Void) -> Void = { _, _ in },
        onDecoded: @escaping @Sendable (DecodedVideo) -> Void
    ) {
        self.connection = connection
        self.options = options
        makeHello = hello
        self.admit = admit
        self.onStart = onStart
        self.onOverlay = onOverlay
        self.onTiles = onTiles
        self.onVerify = onVerify
        self.onDecoded = onDecoded
    }

    /// What the overlay shows now: the sender's last seconds and this Mac's own measurements.
    public func overlayStats() -> OverlayStats {
        OverlayStats(
            sender: lock.withLock { senderHistory },
            receivedFPS: received.lastSecondCount,
            decodedFPS: decoded.lastSecondCount,
            displayedFPS: displayed.lastSecondCount,
            decodeMilliseconds: decoded.lastSecondAverage,
            decodeMaxMilliseconds: decoded.spanMaximum
        )
    }

    /// Starts the connection. `onEnd` runs once, after the frames still waiting were decoded.
    public func run(onEnd: @escaping @Sendable (Summary) -> Void) {
        connection.start { [self] event in
            guard !stopped || isClosed(event) else { return }
            switch event {
            case .ready(let path):
                lock.withLock { summary.path = path }
            case .message(.hello(let peer), _):
                greet(peer)
            case .message(.ping(let ping), let arrivedAt):
                connection.send(.pong(Pong(sequence: ping.sequence, pingSentAt: ping.sentAt, receivedAt: arrivedAt, sentAt: MonotonicClock.now())))
            case .message(.videoFrame(let frame), let arrivedAt):
                guard let offer else { return violate(.unexpected("vídeo antes da apresentação")) }
                do {
                    try offer.check(frame)
                } catch let error as SessionError {
                    return violate(error)
                } catch {
                    return violate(.outsideOffer(String(describing: error)))
                }
                // Confirmed on arrival, before decoding: the sender measures its queue by this.
                connection.send(.frameAck(FrameAck(sequence: frame.sequence, arrivedAt: arrivedAt)))
                received.add()
                decodeQueue.async { self.process(frame, arrivedAt: arrivedAt, offer: offer) }
            case .message(.tileUpdate(let update), let arrivedAt):
                guard let offer else { return violate(.unexpected("pedaços antes da apresentação")) }
                do {
                    try offer.check(update)
                } catch let error as SessionError {
                    return violate(error)
                } catch {
                    return violate(.outsideOffer(String(describing: error)))
                }
                connection.send(.frameAck(FrameAck(sequence: update.sequence, arrivedAt: arrivedAt)))
                received.add()
                decodeQueue.async { self.process(update, arrivedAt: arrivedAt) }
            case .message(.verify(let request), _):
                guard let offer, let grid = offer.grid, request.cell == grid.cell else {
                    return violate(.unexpected("conferência fora de uma sessão sem perdas"))
                }
                // After the pieces before it were handed over.
                decodeQueue.async {
                    let connection = self.connection
                    self.onVerify(request) { result in connection.send(.verifyResult(result)) }
                }
            case .message(.senderStats(let stats), _):
                // Only within a session; the last five seconds.
                guard offer != nil else { return }
                lock.withLock {
                    senderHistory.append(stats)
                    if senderHistory.count > Int(StatsWindow.spanSeconds) { senderHistory.removeFirst() }
                }
            case .message(.overlay(let command), _):
                guard offer != nil else { return }
                onOverlay(command.show)
            case .message:
                break
            case .closed(let error):
                reportTimer?.cancel()
                reportTimer = nil
                // The sender closing its side is how a session ends normally ("Desconectar").
                if let error, error != .peerClosed {
                    lock.withLock { if summary.error == nil { summary.error = error.description } }
                }
                decodeQueue.async {
                    onEnd(self.lock.withLock { self.summary })
                }
            }
        }
    }

    /// The frame `sequence` reached the screen at `time` (this Mac's `MonotonicClock`).
    public func markDisplayed(sequence: UInt32, at time: UInt64) {
        let found = lock.withLock { () -> Bool in
            guard pending[sequence] != nil else { return false }
            pending[sequence]?.displayedAt = time
            summary.framesDisplayed += 1
            return true
        }
        if found { displayed.add() }
    }

    public func cancel() {
        connection.cancel()
    }

    /// Lossless: asks the sender for the whole picture again (the screen lost pieces, #19).
    public func requestRefresh() {
        decodeQueue.async { self.requestKeyFrame(after: 0) }
    }

    // MARK: - On the connection's queue

    private func isClosed(_ event: ConnectionEvent) -> Bool {
        if case .closed = event { return true }
        return false
    }

    private func greet(_ peer: Hello) {
        guard offer == nil else { return violate(.unexpected("segunda apresentação")) }
        guard peer.role == .sender, let proposed = peer.video else {
            return refuse("o outro lado não propôs vídeo (não é o 2Displays do MacBook)")
        }
        if let reason = proposed.refusal(maximum: options.maximum) ?? admit(peer) {
            return refuse(reason)
        }
        offer = proposed
        lock.withLock {
            summary.greeted = true
            summary.offer = proposed
            summary.sender = peer
        }
        var reply = makeHello()
        reply.video = proposed
        connection.send(.hello(reply))
        startReports()
        log.notice("Session accepted: \(proposed.width, privacy: .public)×\(proposed.height, privacy: .public)")
        onStart(proposed, peer)
    }

    /// Answers with the reason and closes once the answer left.
    private func refuse(_ reason: String) {
        stopped = true
        lock.withLock { summary.error = "recusado: \(reason)" }
        log.notice("Session refused: \(reason, privacy: .public)")
        var reply = makeHello()
        reply.refusal = reason
        let connection = self.connection
        connection.send(.hello(reply)) { _ in connection.cancel() }
    }

    private func violate(_ error: SessionError) {
        guard !stopped else { return }
        stopped = true
        lock.withLock { summary.error = error.description }
        log.error("Session closed: \(error.description, privacy: .public)")
        connection.cancel()
    }

    private func startReports() {
        let timer = DispatchSource.makeTimerSource(queue: decodeQueue)
        timer.schedule(deadline: .now() + options.reportInterval, repeating: options.reportInterval)
        timer.setEventHandler { [weak self] in self?.sendReport() }
        reportTimer = timer
        timer.resume()
    }

    // MARK: - On the decode queue

    private func process(_ frame: VideoFrame, arrivedAt: UInt64, offer: VideoOffer) {
        intervalMessages += 1
        intervalBytes += frame.nalUnits.count + frame.parameterSets.reduce(0) { $0 + $1.count }
        var arrival = ReceiverReport.Arrival(sequence: frame.sequence, sentAt: frame.captureTime, arrivedAt: arrivedAt)
        do {
            if waitingForKeyFrame && !frame.isKeyFrame {
                // Without its reference this frame would decode into garbage.
            } else {
                if frame.isKeyFrame, !frame.parameterSets.isEmpty {
                    try offer.check(parameterSets: frame.parameterSets)
                }
                let decoded = try decoder(for: frame).decode(frame)
                waitingForKeyFrame = false
                arrival.decodedAt = decoded.decodedAt
                intervalDecodeTimes.append(decoded.decodeMilliseconds)
                self.decoded.add(decoded.decodeMilliseconds)
                intervalDecoded += 1
                lock.withLock { summary.framesDecoded += 1 }
                // Recorded before it is handed over, so `markDisplayed` finds it.
                keep(arrival)
                onDecoded(DecodedVideo(sequence: frame.sequence, captureTime: frame.captureTime, image: decoded.image, decodedAt: decoded.decodedAt))
                if frame.sequence == options.requestKeyframeAfter { requestKeyFrame(after: frame.sequence) }
                return
            }
        } catch let error as SessionError {
            // The connection's queue owns `stopped`; the close itself is safe from here.
            lock.withLock { if summary.error == nil { summary.error = error.description } }
            log.error("Session closed: \(error.description, privacy: .public)")
            connection.cancel()
            return
        } catch {
            if intervalErrors.count < 20 { intervalErrors.append("quadro \(frame.sequence): \(error)") }
            lock.withLock { if summary.errors.count < 50 { summary.errors.append("quadro \(frame.sequence): \(error)") } }
            if !waitingForKeyFrame {
                waitingForKeyFrame = true
                requestKeyFrame(after: frame.sequence)
            }
        }
        keep(arrival)
    }

    /// A lossless message: every one is decompressed and handed over, in order (#19). One that
    /// does not come back to its size closes the session: the picture would be wrong from then on.
    private func process(_ update: TileUpdate, arrivedAt: UInt64) {
        intervalMessages += 1
        intervalBytes += update.payloadSize
        var arrival = ReceiverReport.Arrival(sequence: update.sequence, sentAt: update.captureTime, arrivedAt: arrivedAt)
        let tiles: DecodedTiles
        do {
            tiles = try losslessDecoder.decode(update)
        } catch {
            lock.withLock { if summary.error == nil { summary.error = "pedaço sem perdas inválido: \(error)" } }
            log.error("Session closed: lossless piece \(String(describing: error), privacy: .public)")
            connection.cancel()
            return
        }
        arrival.decodedAt = tiles.decodedAt
        intervalDecodeTimes.append(tiles.decodeMilliseconds)
        decoded.add(tiles.decodeMilliseconds)
        intervalDecoded += 1
        lock.withLock { summary.framesDecoded += 1 }
        keep(arrival)
        onTiles(tiles)
    }

    private func keep(_ arrival: ReceiverReport.Arrival) {
        lock.withLock {
            if pending.count >= Self.maxPending, let oldest = pending.keys.min() { pending[oldest] = nil }
            pending[arrival.sequence] = arrival
        }
    }

    private func decoder(for frame: VideoFrame) throws -> VideoDecoder {
        if let decoder { return decoder }
        guard frame.isKeyFrame, !frame.parameterSets.isEmpty else {
            throw CodecError.malformedFrame("sem decodificador ainda e o quadro não é keyframe")
        }
        let created = try VideoDecoder(codec: frame.codec, parameterSets: frame.parameterSets, requireHardware: options.requireHardware, format: .nv12)
        decoder = created
        usingHardware = created.usingHardware
        return created
    }

    private func requestKeyFrame(after sequence: UInt32) {
        intervalKeyframeRequests += 1
        lock.withLock { summary.keyframeRequests += 1 }
        connection.send(.keyframeRequest(KeyframeRequest(lastDecoded: sequence)))
    }

    /// The arrivals displayed, or past the deadline, since the last report.
    private func sendReport() {
        let deadline = options.displayDeadline * 1000
        let now = MonotonicClock.now()
        let settled = lock.withLock { () -> [ReceiverReport.Arrival] in
            let ready = pending.values.filter { $0.displayedAt != nil || MonotonicClock.milliseconds(from: $0.arrivedAt, to: now) > deadline }
            for arrival in ready { pending[arrival.sequence] = nil }
            return ready.sorted { $0.sequence < $1.sequence }
        }
        let decoderSummary = ReceiverReport.DecoderSummary(
            usingHardware: usingHardware,
            decodeMilliseconds: LatencyStats.summary(intervalDecodeTimes),
            framesDecoded: intervalDecoded,
            errors: intervalErrors,
            keyframeRequests: intervalKeyframeRequests
        )
        let report = ReceiverReport(phase: .session, messages: intervalMessages, bytes: intervalBytes, arrivals: settled, decoder: decoderSummary)
        intervalDecodeTimes = []
        intervalErrors = []
        intervalDecoded = 0
        intervalKeyframeRequests = 0
        intervalMessages = 0
        intervalBytes = 0
        connection.send(.stats(report))
    }
}
