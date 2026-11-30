import CoreVideo
import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import TestSupport

/// The apps' whole video path, with the capture replaced by synthetic frames: sender session →
/// the real VideoToolbox encoder → the real transport on 127.0.0.1 → receiver session → the real
/// decoder → the receiver's Metal shader off screen → the texture read back and compared.
/// Never the virtual display, the real capture or the screen.
@Suite("Video session end to end on loopback", .serialized)
struct VideoSessionLoopbackTests {
    static let width = 1280
    static let height = 720

    /// What the receiver drew, compared with the source frames.
    final class Screen: @unchecked Sendable {
        let capture: SyntheticCaptureSource
        let renderer: MetalRenderer
        private let lock = NSLock()
        private var values: [Double] = []
        private var drawn = 0
        private var failures: [String] = []

        init(capture: SyntheticCaptureSource) throws {
            self.capture = capture
            renderer = try MetalRenderer()
        }

        /// Draws like the receiver app, then "presents" it.
        func show(_ video: DecodedVideo, _ receiver: VideoSessionReceiver, compare: Bool) {
            do {
                let output = try renderer.render(video.image.buffer)
                receiver.markDisplayed(sequence: video.sequence, at: MonotonicClock.now())
                var value: Double?
                if compare, let index = capture.frameIndex(captureTime: video.captureTime), let reference = capture.reference(index) {
                    value = PixelBuffers.psnr(reference, output, step: 4)
                }
                lock.withLock {
                    drawn += 1
                    if let value { values.append(value) }
                }
            } catch {
                lock.withLock { failures.append(String(describing: error)) }
            }
        }

        var psnr: [Double] { lock.withLock { values } }
        var drawnFrames: Int { lock.withLock { drawn } }
        var errors: [String] { lock.withLock { failures } }
    }

    /// The session's snapshots and its end.
    final class SenderLog: @unchecked Sendable {
        private let lock = NSLock()
        private var displayed = 0
        private var final: SessionSummary?

        func snapshot(_ snapshot: SessionSnapshot) { lock.withLock { displayed += snapshot.framesDisplayed } }
        func ended(_ summary: SessionSummary) { lock.withLock { final = summary } }
        var framesDisplayed: Int { lock.withLock { displayed } }
        var summary: SessionSummary? { lock.withLock { final } }
    }

    func configuration(_ input: PixelInput, megabits: Double = 8, drop: DropPolicy = DropPolicy()) -> VideoSessionSender.Configuration {
        VideoSessionSender.Configuration(
            encoder: EncoderConfiguration(codec: .hevc, width: Self.width, height: Self.height, megabits: megabits, lowLatency: false, input: input),
            drop: drop, pingInterval: 0.05, responseTimeout: 5, snapshotInterval: 0.2
        )
    }

    static let receiverOptions = VideoSessionReceiver.Options(maximum: .iMacRetina4K, reportInterval: 0.2, displayDeadline: 0.3)

    /// Runs one session until the receiver reported `expected` frames as displayed (or `timeout`).
    func run(
        _ capture: SyntheticCaptureSource,
        configuration: VideoSessionSender.Configuration,
        receiverOptions: VideoSessionReceiver.Options = receiverOptions,
        compare: Bool = true,
        port: ((LoopbackPair) async throws -> UInt16)? = nil,
        until expected: @escaping (SenderLog, SyntheticCaptureSource) -> Bool,
        timeout: Double = 20
    ) async throws -> (SessionSummary, Screen) {
        let screen = try Screen(capture: capture)
        let pair = try await LoopbackPair.videoReceiver(options: receiverOptions, onDecoded: { video, receiver in
            screen.show(video, receiver, compare: compare)
        })
        defer { pair.stop() }
        let connection = try MessageConnection.connect(host: "127.0.0.1", port: try await port?(pair) ?? pair.port)
        let sender = try VideoSessionSender(configuration: configuration, connection: connection, hello: FakeSystem.sender())
        let log = SenderLog()
        let reply = try await sender.start(source: capture, onSnapshot: { log.snapshot($0) }, onEnd: { log.ended($0) })
        #expect(reply.video == sender.offer)

        let deadline = Date().addingTimeInterval(timeout)
        while !expected(log, capture) && Date() < deadline && log.summary == nil {
            try await Task.sleep(for: .milliseconds(20))
        }
        await sender.stop(reason: "fim do teste")
        let summary = try #require(log.summary, "a sessão não terminou")
        return (summary, screen)
    }

    @Test("Every frame drawn by Metal, one key frame, PSNR above 30 dB", arguments: [PixelInput.yuv420v, .bgra])
    func wholePath(_ input: PixelInput) async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: input, frames: 60)
        let (summary, screen) = try await run(capture, configuration: configuration(input)) { log, _ in log.framesDisplayed >= 60 }

        #expect(summary.framesCaptured == 60)
        #expect(summary.framesSent == 60)
        #expect(summary.framesDropped.isEmpty, "\(summary.framesDropped)")
        #expect(summary.keyFrames == 1)
        #expect(summary.encodeErrors.isEmpty)
        #expect(summary.framesDecoded == 60)
        #expect(summary.framesDisplayed == 60)
        #expect(summary.receiverErrors.isEmpty)
        #expect(summary.usingHardwareDecoder == true)
        #expect(summary.receiver?.video == VideoOffer(codec: .hevc, width: Self.width, height: Self.height))
        #expect(summary.path?.interfaceType == "loopback")
        #expect(summary.clock != nil)
        #expect(summary.endReason == "fim do teste")
        // The seconds are in the summary, and together they never count more than the whole session
        // (the moment after the last interval is in the totals only).
        let intervals = try #require(summary.intervals)
        #expect(!intervals.isEmpty)
        #expect(intervals.reduce(0) { $0 + $1.framesCaptured } <= summary.framesCaptured)
        #expect(intervals.reduce(0) { $0 + $1.framesDisplayed } <= summary.framesDisplayed)

        #expect(screen.errors.isEmpty, "\(screen.errors)")
        #expect(screen.drawnFrames == 60)
        #expect(screen.psnr.count == 60)
        #expect(try #require(screen.psnr.min()) > 30, "PSNR: \(screen.psnr)")

        // No latency check here: the readback and the PSNR on the decode queue slow it down.
        let toDisplayed = try #require(summary.captureToDisplayed)
        #expect(toDisplayed.count == 60)
        #expect(toDisplayed.min > 0, "atraso negativo: o relógio errou")
        #expect(try #require(summary.captureToEncoded).count == 60)
    }

    @Test("The delay from capture to the screen stays low when the receiver keeps up")
    func delay() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .yuv420v, frames: 120)
        let (summary, screen) = try await run(capture, configuration: configuration(.yuv420v), compare: false) { log, _ in log.framesDisplayed >= 120 }
        #expect(screen.errors.isEmpty)
        #expect(summary.framesDropped.isEmpty, "\(summary.framesDropped)")
        let toDisplayed = try #require(summary.captureToDisplayed)
        #expect(toDisplayed.count == 120)
        #expect(toDisplayed.min > 0, "atraso negativo: o relógio errou")
        // Loopback, a debug build and a 720p frame: well under 100 ms (the real path is measured on the Macs).
        #expect(toDisplayed.p95 < 100, "captura → tela: \(toDisplayed)")
        #expect(summary.peakQueuedBytes < 1_000_000, "fila: \(summary.peakQueuedBytes)")
    }

    @Test("A key frame on request in the middle of the session")
    func keyFrameOnRequest() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .yuv420v, frames: 60)
        var options = Self.receiverOptions
        options.requestKeyframeAfter = 10
        let (summary, _) = try await run(capture, configuration: configuration(.yuv420v), receiverOptions: options, compare: false) { log, _ in log.framesDisplayed >= 60 }
        #expect(summary.keyframeRequests == 1)
        #expect(summary.keyFrames == 2)
        #expect(summary.framesDecoded == 60)
        #expect(summary.receiverErrors.isEmpty)
    }

    @Test("A busy encoder: frames dropped before it, and every frame that left decodes")
    func encoderBusy() async throws {
        // Two frames at each tick: the second finds the first still inside the encoder.
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .yuv420v, frames: 80, burst: 2)
        let drop = DropPolicy(maxFramesInEncoder: 1)
        let settle = Settle()
        let (summary, _) = try await run(capture, configuration: configuration(.yuv420v, drop: drop), compare: false) { _, capture in
            capture.delivered >= 80 && settle.elapsed(1.5)
        }
        let dropped = summary.framesDropped["encoderBusy"] ?? 0
        #expect(dropped > 0, "nenhum quadro descartado")
        #expect(summary.framesSent + dropped == summary.framesCaptured)
        #expect(summary.keyFrames == 1)
        #expect(summary.framesDecoded == summary.framesSent)
        #expect(summary.receiverErrors.isEmpty, "\(summary.receiverErrors)")
    }

    @Test("A stalled network: frames dropped before the encoder, none lost after it")
    func networkStall() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .yuv420v, frames: 240)
        let drop = DropPolicy(maxQueueMilliseconds: 10, minQueueBytes: 32 * 1024)
        let link = LinkBox()
        let settle = Settle()
        let (summary, _) = try await run(
            capture, configuration: configuration(.yuv420v, megabits: 30, drop: drop), compare: false,
            port: { pair in
                let relay = ThrottledLink(targetPort: pair.port, bufferLimit: 16 * 1024)
                link.relay = relay
                return try await relay.start()
            },
            until: { _, capture in
                // Stalled from frame 30 to frame 150 (two seconds), then free again.
                if capture.delivered >= 30 && capture.delivered < 150 { link.set(.stalled) } else if capture.delivered >= 150 { link.set(.normal) }
                return capture.delivered >= 240 && settle.elapsed(1.5)
            },
            timeout: 30
        )
        link.relay?.stop()
        let dropped = summary.framesDropped["networkBacklog"] ?? 0
        #expect(dropped > 0, "nenhum quadro descartado; fila máxima \(summary.peakQueuedBytes) bytes")
        #expect(summary.framesSent + dropped + (summary.framesDropped["encoderBusy"] ?? 0) == summary.framesCaptured)
        #expect(summary.framesDecoded == summary.framesSent, "enviados \(summary.framesSent), decodificados \(summary.framesDecoded)")
        #expect(summary.receiverErrors.isEmpty, "\(summary.receiverErrors)")
    }

    @Test("The screen's changes (#18): the audit agrees with the truth, and only the session summary keeps them", arguments: [PixelInput.yuv420v, .bgra])
    func damageAudit(_ input: PixelInput) async throws {
        // 60 frames scrolling (the whole frame changes), then 60 still (nothing changes).
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: input, frames: 120, reportsDamage: true)
        let kept = KeptReceiver()
        let pair = try await LoopbackPair.videoReceiver(options: Self.receiverOptions, onAccept: { kept.receiver = $0 }, onDecoded: { video, receiver in
            receiver.markDisplayed(sequence: video.sequence, at: MonotonicClock.now())
        })
        defer { pair.stop() }
        let connection = try MessageConnection.connect(host: "127.0.0.1", port: pair.port)
        let sender = try VideoSessionSender(configuration: configuration(input), connection: connection, hello: FakeSystem.sender())
        let log = SenderLog()
        _ = try await sender.start(source: capture, onEnd: { log.ended($0) })
        let settle = Settle()
        let deadline = Date().addingTimeInterval(20)
        while !(capture.delivered >= 120 && settle.elapsed(0.6)) && Date() < deadline {
            try await Task.sleep(for: .milliseconds(20))
        }
        let overlay = try #require(kept.receiver).overlayStats()
        await sender.stop(reason: "fim do teste")
        let summary = try #require(log.summary)

        var total = DamageInterval()
        for interval in summary.intervals ?? [] { if let damage = interval.damage { total.add(damage) } }
        #expect(total.frames == summary.framesCaptured)
        #expect(total.audited > 0, "nenhum par comparado")
        #expect(total.changedCells > 0)
        #expect(total.missedAsPixels == 0, "a auditoria acusou células esquecidas: \(total)")
        #expect(total.changedWithoutRects == 0, "quadros parados com bytes diferentes: \(total)")
        #expect(total.emptyFrames > 0)
        #expect(total.scaleFactor == 2)
        let report = try #require(SessionReport(summary).damage)
        #expect(report.unit == "pixels")

        // The iMac's overlay gets the seconds without the screen's changes.
        #expect(!overlay.sender.isEmpty)
        #expect(overlay.sender.allSatisfy { $0.snapshot.damage == nil })
    }

    final class KeptReceiver: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: VideoSessionReceiver?
        var receiver: VideoSessionReceiver? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }

    /// Counts from the first call: after the last capture, the last reports need a moment to arrive.
    final class Settle {
        private var start: Date?

        func elapsed(_ seconds: Double) -> Bool {
            let start = self.start ?? Date()
            self.start = start
            return Date().timeIntervalSince(start) > seconds
        }
    }

    final class LinkBox: @unchecked Sendable {
        var relay: ThrottledLink?
        private var mode: ThrottledLink.Mode = .normal

        func set(_ newMode: ThrottledLink.Mode) {
            guard newMode != mode else { return }
            mode = newMode
            relay?.set(newMode)
        }
    }
}
