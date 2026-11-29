import CoreVideo
import Foundation

public struct LiveStreamConfiguration: Codable, Equatable, Sendable {
    /// The full frame and the total bitrate.
    public var encoder: EncoderConfiguration
    public var tiles: Int
    public var seconds: Double
    /// Unloaded pings before and after, for the clock offset.
    public var clockBurstSeconds: Double
    /// Pings during the stream, to notice a dead link.
    public var pingRate: Double
    public var responseTimeout: Double

    public init(encoder: EncoderConfiguration, tiles: Int = 1, seconds: Double = 20, clockBurstSeconds: Double = 1, pingRate: Double = 10, responseTimeout: Double = 5) {
        self.encoder = encoder
        self.tiles = tiles
        self.seconds = seconds
        self.clockBurstSeconds = clockBurstSeconds
        self.pingRate = pingRate
        self.responseTimeout = responseTimeout
    }
}

public struct LiveStreamReport: Codable, Equatable, Sendable {
    public var probeVersion: String
    public var startedAt: String
    public var configuration: LiveStreamConfiguration
    public var sender: Hello
    public var receiver: Hello?
    public var path: PathInfo?
    public var encoders: [EncoderInfo] = []
    public var profiles: [StreamProfile] = []
    public var framesSent = 0
    public var keyFrameSequences: [UInt32] = []
    public var keyframeRequestsReceived = 0
    public var noReordering = true
    /// From capture to the last tile out of the encoder (ms).
    public var encodeMilliseconds: LatencySummary?
    /// Frames that could not leave on time (the encoder or the sender fell behind).
    public var lateFrames = 0
    public var bytesSent = 0
    public var megabitsSent: Double?
    public var framesDecoded: Int?
    public var decoder: ReceiverReport.DecoderSummary?
    /// From capture to the arrival of the whole frame on the listener (ms, one clock).
    public var captureToArrival: LatencySummary?
    /// From capture to the frame out of the listener's decoder (ms, one clock).
    public var captureToDecoded: LatencySummary?
    /// Frames decoded more than two frame periods after capture.
    public var framesOverTwoPeriods: Int?
    public var clockBefore: ClockSync.Estimate?
    public var clockAfter: ClockSync.Estimate?
    public var error: String?
    public var failedPhase: String?

    public var passed: Bool { error == nil }
}

/// The sender side of the live stream (`stream`): encodes fictitious frames at the frame rate and
/// sends each one as soon as it is ready; honors the listener's key frame requests.
public struct LiveStreamSender: Sendable {
    public var configuration: LiveStreamConfiguration

    public init(configuration: LiveStreamConfiguration) {
        self.configuration = configuration
    }

    public func run(connection: MessageConnection, sender: Hello, provider: @escaping @Sendable (Int, TileRect, CVPixelBuffer) -> Void, progress: @escaping @Sendable (String) -> Void = { _ in }) async -> LiveStreamReport {
        let inbox = ProbeInbox()
        connection.start { inbox.record($0) }
        defer { connection.cancel() }

        var report = LiveStreamReport(probeVersion: sender.probeVersion, startedAt: ISO8601DateFormatter().string(from: Date()), configuration: configuration, sender: sender)
        var probeConfiguration = NetworkProbeConfiguration()
        probeConfiguration.pingRate = 60
        probeConfiguration.clockBurstSeconds = configuration.clockBurstSeconds
        probeConfiguration.responseTimeout = configuration.responseTimeout
        let clock = NetworkProbe(configuration: probeConfiguration)

        var phase = "conexão"
        do {
            report.path = try await inbox.wait("a conexão", timeout: 10, inactivity: false) { $0.path }
            phase = "apresentação"
            connection.send(.hello(sender))
            report.receiver = try await inbox.wait("a apresentação do outro lado", timeout: configuration.responseTimeout) { $0.hello }

            phase = "codificador"
            let encoder = try TiledEncoder(configuration: configuration.encoder, tiles: configuration.tiles)
            report.encoders = encoder.infos

            phase = "relógio"
            report.clockBefore = try await clock.clockBurst(connection, inbox)

            phase = "vídeo"
            progress("\(configuration.encoder.label)\(configuration.tiles > 1 ? " em \(configuration.tiles) faixas" : "") por \(NetworkProbe.seconds(configuration.seconds))…")
            try await stream(encoder, connection, inbox, &report, provider: provider)
            let received = try await waitForReport(connection, inbox)

            phase = "relógio"
            report.clockAfter = try await clock.clockBurst(connection, inbox)
            Self.analyze(received, into: &report)
        } catch {
            report.error = (error as? ConnectionError)?.description ?? String(describing: error)
            report.failedPhase = phase
        }
        return report
    }

    private func stream(_ encoder: TiledEncoder, _ connection: MessageConnection, _ inbox: ProbeInbox, _ report: inout LiveStreamReport, provider: (Int, TileRect, CVPixelBuffer) -> Void) async throws {
        let rate = configuration.encoder.frameRate
        let frames = max(1, Int(configuration.seconds * rate))
        let pingEvery = max(1, Int((rate / max(configuration.pingRate, 0.001)).rounded()))
        let period = 1 / rate
        let start = ContinuousClock.now
        var encodeTimes: [Double] = []
        var pingsSent = 0
        let queue = OrderedFrames()
        _ = inbox.takePongs()
        _ = inbox.takeKeyframeRequests()

        // Sends each frame as soon as it comes out, in order, without waiting for the next capture.
        func send(_ ready: [Result<TiledFrame, Error>]) throws {
            for outcome in ready {
                var tiled = try outcome.get()
                if tiled.index == frames - 1 {
                    for tile in tiled.frames.indices { tiled.frames[tile].flags.insert(.last) }
                }
                for frame in tiled.frames { connection.send(.videoFrame(frame)) }
                encodeTimes.append(tiled.encodeMilliseconds)
                report.framesSent += 1
                report.bytesSent += tiled.bytes
                report.noReordering = report.noReordering && tiled.decodeOrderMatchesPresentation
                if tiled.isKeyFrame {
                    report.keyFrameSequences.append(UInt32(tiled.index))
                    if report.profiles.isEmpty {
                        report.profiles = tiled.frames.compactMap { StreamProfile.read(parameterSets: $0.parameterSets, codec: $0.codec) }
                    }
                }
            }
        }

        do {
            for index in 0..<frames {
                let due = start + .seconds(period * Double(index))
                while true {
                    try send(queue.takeReady())
                    if ContinuousClock.now >= due { break }
                    try await NetworkProbe.sleep(until: min(due, .now + .milliseconds(1)))
                }
                try inbox.checkOpen()
                if pingsSent > inbox.pongCount { try inbox.checkResponsive(timeout: configuration.responseTimeout) }
                while queue.inFlight >= EncodeBenchmark.maxInFlight {
                    try send(queue.takeReady())
                    try await Task.sleep(for: .milliseconds(1))
                }
                if ContinuousClock.now > due + .seconds(period / 2) { report.lateFrames += 1 }

                let requests = inbox.takeKeyframeRequests()
                report.keyframeRequestsReceived += requests
                queue.markSubmitted()
                encoder.submit(index: index, forceKeyFrame: requests > 0, provider: provider) { queue.deliver(index, $0) }
                try send(queue.takeReady())

                if index % pingEvery == 0 && index != frames - 1 {
                    connection.send(.ping(Ping(sequence: UInt32(pingsSent), sentAt: MonotonicClock.now())))
                    pingsSent += 1
                }
            }
            encoder.finish()
            let deadline = ContinuousClock.now + .seconds(10)
            while queue.taken < frames && ContinuousClock.now < deadline {
                try send(queue.takeReady())
                try await Task.sleep(for: .milliseconds(1))
            }
            if queue.taken < frames { throw CodecError.noOutput }
        } catch {
            encoder.finish()
            throw error
        }
        report.encodeMilliseconds = LatencyStats.summary(encodeTimes)
        report.megabitsSent = EncodeBenchmark.megabits(report.bytesSent, frames: report.framesSent, rate: rate)
    }

    /// The listener reports after decoding the last frame, which may take a while if it fell
    /// behind. Pings keep going meanwhile: a slow listener answers them, a dead one does not.
    private func waitForReport(_ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> ReceiverReport {
        let start = ContinuousClock.now
        var lastPing = ContinuousClock.now - .seconds(1)
        var sequence: UInt32 = 1_000_000
        while true {
            if let report = inbox.take({ $0.report(for: .liveVideo) }) { return report }
            try inbox.checkOpen()
            try inbox.checkResponsive(timeout: configuration.responseTimeout)
            if ContinuousClock.now - start > .seconds(60) { throw ConnectionError.timeout("o relatório do vídeo") }
            if ContinuousClock.now - lastPing > .milliseconds(100) {
                connection.send(.ping(Ping(sequence: sequence, sentAt: MonotonicClock.now())))
                sequence &+= 1
                lastPing = .now
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Brings the listener's times to the sender's clock.
    static func analyze(_ received: ReceiverReport, into report: inout LiveStreamReport) {
        report.decoder = received.decoder
        report.framesDecoded = received.decoder?.framesDecoded
        var toArrival: [Double] = []
        var toDecoded: [Double] = []
        for arrival in received.arrivals {
            guard let offset = ClockSync.Estimate.offset(at: arrival.sentAt, before: report.clockBefore, after: report.clockAfter) else { continue }
            toArrival.append(MonotonicClock.milliseconds(from: arrival.sentAt, to: arrival.arrivedAt) - offset)
            if let decodedAt = arrival.decodedAt {
                toDecoded.append(MonotonicClock.milliseconds(from: arrival.sentAt, to: decodedAt) - offset)
            }
        }
        report.captureToArrival = LatencyStats.summary(toArrival)
        report.captureToDecoded = LatencyStats.summary(toDecoded)
        let twoPeriods = 2000 / report.configuration.encoder.frameRate
        report.framesOverTwoPeriods = toDecoded.isEmpty ? nil : toDecoded.filter { $0 > twoPeriods }.count
    }
}
