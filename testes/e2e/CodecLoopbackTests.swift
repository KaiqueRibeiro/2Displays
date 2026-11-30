import CoreVideo
import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit
import TestSupport

/// Synthetic frames → the real VideoToolbox encoder (M2) → the real transport on 127.0.0.1 →
/// the real decoder, compared with the source.
@Suite("Codec end to end on loopback", .serialized)
struct CodecLoopbackTests {
    static let width = 1280
    static let height = 720
    static let configuration = CodecSamples.configuration(width: width, height: height, megabits: 8)

    /// The source frames again, to compare with what came out of the decoder.
    final class Reference: @unchecked Sendable {
        let source: SyntheticFrameSource
        private let pool: CVPixelBufferPool
        private let lock = NSLock()
        private var values: [Double] = []

        init(scrollFrames: Int) {
            source = SyntheticFrameSource(width: CodecLoopbackTests.width, height: CodecLoopbackTests.height, scrollFrames: scrollFrames)
            pool = PixelBuffers.makePool(width: CodecLoopbackTests.width, height: CodecLoopbackTests.height)!
        }

        func compare(_ frame: VideoFrame, _ decoded: DecodedFrame) {
            guard let original = source.frame(Int(frame.sequence), pool: pool),
                  let value = PixelBuffers.psnr(original, decoded.image.buffer, step: 4) else { return }
            lock.withLock { values.append(value) }
        }

        var psnr: [Double] { lock.withLock { values } }
    }

    func live(seconds: Double = 1, tiles: Int = 1) -> LiveStreamConfiguration {
        LiveStreamConfiguration(encoder: Self.configuration, tiles: tiles, seconds: seconds, clockBurstSeconds: 0.25, responseTimeout: 3)
    }

    @Test("Encode and decode in the process: one key frame, no reordering, PSNR above 30 dB")
    func encodeDecode() async throws {
        let reference = Reference(scrollFrames: 30)
        let encoder = try TiledEncoder(configuration: Self.configuration, tiles: 1)
        var decoder: VideoDecoder?
        var keyFrames: [Int] = []
        for index in 0..<40 {
            let tiled = try await encoder.encode(index: index) { index, rect, buffer in reference.source.write(frame: index, region: rect, into: buffer) }
            #expect(tiled.decodeOrderMatchesPresentation, "quadro \(index): DTS diferente do PTS")
            if tiled.isKeyFrame { keyFrames.append(index) }
            let frame = try #require(tiled.frames.first)
            if decoder == nil { decoder = try VideoDecoder(codec: .hevc, parameterSets: frame.parameterSets, format: .bgra) }
            reference.compare(frame, try decoder!.decode(frame))
        }
        encoder.finish()
        #expect(keyFrames == [0])
        #expect(decoder?.usingHardware == true)
        #expect(reference.psnr.count == 40)
        #expect(try #require(reference.psnr.min()) > 30, "PSNR: \(reference.psnr)")
    }

    @Test("Live over the real transport: every frame decoded, one key frame, PSNR above 30 dB")
    func liveStream() async throws {
        let reference = Reference(scrollFrames: 30)
        let pair = try await LoopbackPair.streamReceiver(options: .init(format: .bgra)) { frame, decoded in reference.compare(frame, decoded) }
        defer { pair.stop() }
        let report = await LiveStreamSender(configuration: live()).run(
            connection: try pair.connect(), sender: FakeSystem.sender(),
            provider: { index, rect, buffer in reference.source.write(frame: index, region: rect, into: buffer) }
        )
        #expect(report.passed, "erro na fase \(report.failedPhase ?? ""): \(report.error ?? "")")
        #expect(report.framesSent == 60)
        #expect(report.framesDecoded == 60)
        #expect(report.keyFrameSequences == [0])
        #expect(report.noReordering)
        #expect(report.decoder?.errors == [])
        #expect(report.decoder?.usingHardware == true)
        // No latency check here: the BGRA conversion and the PSNR on the decode queue slow it down.
        #expect(report.captureToDecoded?.count == 60)
        #expect(reference.psnr.count == 60)
        #expect(try #require(reference.psnr.min()) > 30, "PSNR: \(reference.psnr)")
    }

    @Test("A key frame on request in the middle of the stream")
    func keyFrameOnRequest() async throws {
        let reference = Reference(scrollFrames: 30)
        let pair = try await LoopbackPair.streamReceiver(options: .init(format: .bgra, requestKeyframeAfter: 10))
        defer { pair.stop() }
        let report = await LiveStreamSender(configuration: live()).run(
            connection: try pair.connect(), sender: FakeSystem.sender(),
            provider: { index, rect, buffer in reference.source.write(frame: index, region: rect, into: buffer) }
        )
        #expect(report.passed, "erro: \(report.error ?? "")")
        #expect(report.keyframeRequestsReceived == 1)
        #expect(report.decoder?.keyframeRequests == 1)
        #expect(report.keyFrameSequences.count == 2)
        #expect(report.keyFrameSequences.first == 0)
        // The request leaves when the listener has decoded frame 10; the next frame encoded after
        // it arrives is the key frame.
        let second = try #require(report.keyFrameSequences.last)
        #expect(second > 10 && second < 60, "keyframe pedido depois do quadro 10 saiu no \(second)")
        #expect(report.framesDecoded == 60)
    }

    @Test("Two tiles: two streams, each decoded, each inside its own level")
    func twoTiles() async throws {
        let reference = Reference(scrollFrames: 30)
        let pair = try await LoopbackPair.streamReceiver(options: .init(format: .nv12))
        defer { pair.stop() }
        let report = await LiveStreamSender(configuration: live(tiles: 2)).run(
            connection: try pair.connect(), sender: FakeSystem.sender(),
            provider: { index, rect, buffer in reference.source.write(frame: index, region: rect, into: buffer) }
        )
        #expect(report.passed, "erro: \(report.error ?? "")")
        #expect(report.framesSent == 60)
        #expect(report.framesDecoded == 120, "duas faixas por quadro")
        #expect(report.profiles.count == 2)
        #expect(report.encoders.count == 2)
        // NV12 and nothing else on the decode queue, like the real receiver.
        let toDecoded = report.captureToDecoded
        #expect((toDecoded?.p50 ?? .infinity) < 100, "captura → decodificado: \(String(describing: toDecoded))")
    }
}
