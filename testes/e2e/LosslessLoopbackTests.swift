import CoreVideo
import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import TestSupport

/// The lossless mode end to end (#19): synthetic BGRA frames → the sender's copy and pieces → the
/// real transport on 127.0.0.1 → the receiver's checks and decompression → a picture, compared
/// byte for byte with the source. Never the real screen.
@Suite("Lossless mode end to end on loopback", .serialized)
struct LosslessLoopbackTests {
    static let width = 1280
    static let height = 720

    static func configuration(budget: Int = 1 << 20) -> VideoSessionSender.Configuration {
        VideoSessionSender.Configuration(
            encoder: EncoderConfiguration(codec: .hevc, width: width, height: height, megabits: 8, lowLatency: false, input: .bgra),
            pingInterval: 0.05, responseTimeout: 5, snapshotInterval: 0.2, mode: .lossless, cell: 64,
            losslessBudgetBytes: budget, quietDelay: 0.15, verifyDelay: 0.4
        )
    }

    static let receiverOptions = VideoSessionReceiver.Options(maximum: .iMacRetina4K, reportInterval: 0.2, displayDeadline: 0.3)

    final class Kept: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: VideoSessionReceiver?
        private var verified: [VerifyResult] = []
        var receiver: VideoSessionReceiver? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
        func answered(_ result: VerifyResult) { lock.withLock { verified.append(result) } }
        var answers: [VerifyResult] { lock.withLock { verified } }
    }

    /// Runs a lossless session until the capture is over and the receiver answered a check.
    func run(_ capture: SyntheticCaptureSource, budget: Int = 1 << 20, port: ((LoopbackPair) async throws -> UInt16)? = nil, during: @escaping (SyntheticCaptureSource) -> Void = { _ in }) async throws -> (SessionSummary, TileCanvas, Kept) {
        let canvas = TileCanvas(width: Self.width, height: Self.height)
        let kept = Kept()
        let pair = try await LoopbackPair.videoReceiver(
            options: Self.receiverOptions,
            onAccept: { kept.receiver = $0 },
            onTiles: { tiles in
                canvas.apply(tiles)
                kept.receiver?.markDisplayed(sequence: tiles.sequence, at: MonotonicClock.now())
            },
            onVerify: { request, reply in
                let result = canvas.verify(request)
                kept.answered(result)
                reply(result)
            }
        )
        defer { pair.stop() }
        let connection = try MessageConnection.connect(host: "127.0.0.1", port: try await port?(pair) ?? pair.port)
        let sender = try VideoSessionSender(configuration: Self.configuration(budget: budget), connection: connection, hello: FakeSystem.sender())
        let log = VideoSessionLoopbackTests.SenderLog()
        let reply = try await sender.start(source: capture, onEnd: { log.ended($0) })
        #expect(reply.video?.mode == .lossless)
        let deadline = Date().addingTimeInterval(30)
        while !(capture.delivered >= capture.frames && !kept.answers.isEmpty) && Date() < deadline {
            during(capture)
            try await Task.sleep(for: .milliseconds(20))
        }
        await sender.stop(reason: "fim do teste")
        let summary = try #require(log.summary, "a sessão não terminou")
        return (summary, canvas, kept)
    }

    @Test("Scroll, then still: the receiver's picture is the last frame byte for byte, and the check says so")
    func exact() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .bgra, frames: 120, reportsDamage: true)
        let (summary, canvas, kept) = try await run(capture)
        let last = try #require(capture.reference(capture.frames - 1))
        #expect(canvas.matches(last), "a imagem do receptor não é o último quadro")
        #expect(summary.mode == .lossless)
        #expect(summary.framesDecoded == summary.framesSent, "enviados \(summary.framesSent), descomprimidos \(summary.framesDecoded)")
        #expect(summary.receiverErrors.isEmpty, "\(summary.receiverErrors)")
        let verify = try #require(summary.verify)
        #expect(verify.answered >= 1)
        #expect(verify.mismatchedCells == 0)
        #expect(kept.answers.allSatisfy { $0.isExact })
        #expect(summary.framesDisplayed > 0)
        #expect(summary.encodeErrors.isEmpty, "\(summary.encodeErrors)")
    }

    @Test("A capture that never says what changed: the sweep still brings the picture to the last frame")
    func silentCapture() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .bgra, frames: 90, silentDamage: true)
        let (summary, canvas, _) = try await run(capture)
        #expect(canvas.matches(try #require(capture.reference(capture.frames - 1))))
        #expect(summary.verify?.mismatchedCells == 0)
        #expect((summary.verify?.exact ?? 0) >= 1)
    }

    @Test("Shrunk capture (#20): rects in the display's pixels, the picture exact, and the summary knows the display's mode")
    func shrunkCapture() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .bgra, frames: 120, shrunkBy: 0.8)
        let (summary, canvas, _) = try await run(capture)
        #expect(canvas.matches(try #require(capture.reference(capture.frames - 1))), "a imagem do receptor não é o último quadro")
        #expect(summary.verify?.mismatchedCells == 0)
        #expect(summary.receiverErrors.isEmpty, "\(summary.receiverErrors)")
        let seconds = (summary.intervals ?? []).compactMap(\.damage).filter { $0.frames > 0 }
        #expect(!seconds.isEmpty)
        #expect(seconds.allSatisfy { $0.outputScale == 0.8 })
        // The test's capture is 1280 × 720: shrunk by 0.8, it came from a display that looks like 800 × 450.
        #expect(SessionReport(summary).displayModes.map(\.points) == [PixelSize(width: 800, height: 450)])
    }

    @Test("The network stalls for a second in the middle of the scroll: nothing is lost, the queue stays near the budget")
    func stall() async throws {
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .bgra, frames: 180, reportsDamage: true)
        let link = VideoSessionLoopbackTests.LinkBox()
        let budget = 256 * 1024
        let (summary, canvas, _) = try await run(
            capture, budget: budget,
            port: { pair in
                let relay = ThrottledLink(targetPort: pair.port, bufferLimit: 16 * 1024)
                link.relay = relay
                return try await relay.start()
            },
            during: { capture in
                if capture.delivered >= 20 && capture.delivered < 80 { link.set(.stalled) } else if capture.delivered >= 80 { link.set(.normal) }
            }
        )
        link.relay?.stop()
        #expect(canvas.matches(try #require(capture.reference(capture.frames - 1))))
        #expect(summary.verify?.mismatchedCells == 0)
        #expect((summary.framesDropped["networkBacklog"] ?? 0) > 0, "nenhum quadro ficou esperando")
        // At most the budget plus one capture's pieces (a 1280×720 screen, raw at worst).
        #expect(summary.peakQueuedBytes <= budget + Self.width * Self.height * 4, "fila: \(summary.peakQueuedBytes)")
    }

    final class Connections: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [MessageConnection] = []
        func keep(_ connection: MessageConnection) { lock.withLock { kept.append(connection) } }
    }

    @Test("A receiver from before 0.9.0 (echoes the offer without the lossless fields): refused with the reason")
    func olderReceiver() async throws {
        let connections = Connections()
        let pair = try await LoopbackPair.start { connection in
            connections.keep(connection)
            connection.start { event in
                guard case .message(.hello(let hello), _) = event, var video = hello.video else { return }
                video.mode = nil
                video.cell = nil
                var reply = Hello(role: .listener, probeVersion: "0.8.0", osVersion: "macOS fictício", architecture: "x86_64", system: nil)
                reply.video = video
                connection.send(.hello(reply))
            }
        }
        defer { pair.stop() }
        let sender = try VideoSessionSender(configuration: Self.configuration(), connection: try pair.connect(), hello: FakeSystem.sender())
        let capture = SyntheticCaptureSource(width: Self.width, height: Self.height, input: .bgra, frames: 10)
        await #expect {
            _ = try await sender.start(source: capture)
        } throws: { error in
            guard case SessionError.refused(let reason) = error else { return false }
            return reason.contains("versão") && reason.contains("0.8.0")
        }
    }
}

/// The receiver's picture on the GPU (#19): the pieces copied in by the blits, and the copy shader
/// that draws it, both exact.
@Suite("Lossless picture on the GPU", .serialized)
struct LosslessCanvasTests {
    @Test("Pieces copied into the texture, read back and drawn through the copy shader: the source's bytes")
    func exact() throws {
        let width = 1280, height = 720
        let renderer = try MetalRenderer()
        let canvas = try LosslessCanvas(renderer: renderer, size: PixelSize(width: width, height: height))
        let encoder = LosslessEncoder(width: width, height: height, cell: 64)
        let decoder = LosslessDecoder()
        var sequence: UInt32 = 0
        func send(_ frame: CVPixelBuffer) throws {
            let messages = encoder.update(from: frame).messages
            for (index, tiles) in messages.enumerated() {
                try canvas.apply(decoder.decode(TileUpdate(sequence: sequence, captureTime: 0, flags: index == messages.count - 1 ? .last : [], tiles: tiles)))
                sequence += 1
            }
        }
        func bytes(_ buffer: CVPixelBuffer) -> [UInt8] {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            let base = CVPixelBufferGetBaseAddress(buffer)!, stride = CVPixelBufferGetBytesPerRow(buffer)
            var out = [UInt8](repeating: 0, count: width * height * 4)
            for row in 0..<height { out.withUnsafeMutableBytes { _ = memcpy($0.baseAddress! + row * width * 4, base + row * stride, width * 4) } }
            return out
        }

        let source = SyntheticFrameSource(width: width, height: height, scrollFrames: 10)
        let first = try #require(PixelBuffers.makeBuffer(width: width, height: height))
        source.write(frame: 0, into: first)
        try send(first)
        #expect(canvas.hasNewPicture)
        #expect(try canvas.read() == bytes(first))
        #expect(try canvas.readThroughCopy() == bytes(first))

        // Scrolled by a few rows: every cell changes; then the picture follows exactly.
        let second = try #require(PixelBuffers.makeBuffer(width: width, height: height))
        source.write(frame: 3, into: second)
        encoder.markAllCandidates()
        try send(second)
        #expect(try canvas.read() == bytes(second))

        // The check against the sender's hashes.
        let answer = AnswerBox()
        let done = DispatchSemaphore(value: 0)
        try canvas.verify(VerifyRequest(sequence: sequence, cell: 64, hashes: encoder.hashes())) { result in
            answer.result = result
            done.signal()
        }
        done.wait()
        #expect(answer.result?.isExact == true)
    }

    final class AnswerBox: @unchecked Sendable {
        var result: VerifyResult?
    }
}
