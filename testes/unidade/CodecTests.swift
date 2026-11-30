import CoreVideo
import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit
import VideoToolbox

@Suite("Encoder settings")
struct EncoderSettingsTests {
    func configuration(_ codec: VideoCodec, lowLatency: Bool) -> EncoderConfiguration {
        EncoderConfiguration(codec: codec, width: 4096, height: 2304, megabits: 25, lowLatency: lowLatency)
    }

    @Test("Real time, no reordering, key frames only at the start, the bitrate and the frame rate", arguments: [VideoCodec.hevc, .h264], [false, true])
    func common(codec: VideoCodec, lowLatency: Bool) {
        let properties = EncoderSettings.properties(configuration(codec, lowLatency: lowLatency))
        #expect(properties[kVTCompressionPropertyKey_RealTime as String] == .bool(true))
        #expect(properties[kVTCompressionPropertyKey_AllowFrameReordering as String] == .bool(false))
        #expect(properties[kVTCompressionPropertyKey_AverageBitRate as String] == .int(25_000_000))
        #expect(properties[kVTCompressionPropertyKey_ExpectedFrameRate as String] == .double(60))
        #expect(properties[kVTCompressionPropertyKey_MaxKeyFrameInterval as String] == .int(EncoderSettings.maxKeyFrameInterval))
        #expect(EncoderSettings.maxKeyFrameInterval >= 60 * 60 * 10, "pelo menos 10 minutos a 60 fps sem keyframe automático")
    }

    @Test("The profile follows the codec")
    func profile() {
        #expect(EncoderSettings.properties(configuration(.hevc, lowLatency: true))[kVTCompressionPropertyKey_ProfileLevel as String] == .string(kVTProfileLevel_HEVC_Main_AutoLevel as String))
        #expect(EncoderSettings.properties(configuration(.h264, lowLatency: true))[kVTCompressionPropertyKey_ProfileLevel as String] == .string(kVTProfileLevel_H264_High_AutoLevel as String))
    }

    @Test("Low latency asks for its rate control; the normal encoder requires hardware and no frame delay")
    func specification() {
        let low = EncoderSettings.specification(configuration(.hevc, lowLatency: true))
        #expect(low == [kVTVideoEncoderSpecification_EnableLowLatencyRateControl as String: .bool(true)])
        let normal = EncoderSettings.specification(configuration(.hevc, lowLatency: false))
        #expect(normal == [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: .bool(true)])
        #expect(EncoderSettings.properties(configuration(.hevc, lowLatency: false))[kVTCompressionPropertyKey_MaxFrameDelayCount as String] == .int(0))
        #expect(EncoderSettings.properties(configuration(.hevc, lowLatency: true))[kVTCompressionPropertyKey_MaxFrameDelayCount as String] == nil)
    }
}

@Suite("NAL units and parameter sets")
struct NALUnitsTests {
    @Test("Length-prefixed units survive split and join")
    func roundTrip() throws {
        let units = [Data([0x26, 0x01, 0xAA]), Data([0x02, 0x01]), Data(repeating: 7, count: 300)]
        let joined = NALUnits.join(units)
        #expect(joined.count == units.reduce(0) { $0 + $1.count + 4 })
        #expect(try NALUnits.split(joined) == units)
        #expect(try NALUnits.split(Data()) == [])
    }

    @Test("NAL types of HEVC and H.264")
    func types() {
        #expect(NALUnits.type(of: Data([0x40, 0x01]), codec: .hevc) == 32)  // VPS
        #expect(NALUnits.type(of: Data([0x42, 0x01]), codec: .hevc) == 33)  // SPS
        #expect(NALUnits.type(of: Data([0x26, 0x01]), codec: .hevc) == 19)  // IDR_W_RADL
        #expect(NALUnits.type(of: Data([0x67]), codec: .h264) == 7)  // SPS
        #expect(NALUnits.type(of: Data([0x65]), codec: .h264) == 5)  // IDR
        #expect(NALUnits.isParameterSet(Data([0x44, 0x01]), codec: .hevc))
        #expect(!NALUnits.isParameterSet(Data([0x26, 0x01]), codec: .hevc))
        #expect(NALUnits.isParameterSet(Data([0x68]), codec: .h264))
        #expect(NALUnits.type(of: Data(), codec: .hevc) == nil)
    }

    @Test("Emulation prevention bytes are removed")
    func emulationPrevention() {
        #expect(NALUnits.removeEmulationPrevention(Data([0, 0, 3, 1, 0, 0, 3, 0, 5])) == Data([0, 0, 1, 0, 0, 0, 5]))
        #expect(NALUnits.removeEmulationPrevention(Data([0, 3, 0, 0, 2])) == Data([0, 3, 0, 0, 2]))
    }

    /// A fictitious HEVC SPS: Main profile, level 6.0 (idc 180), with an emulation prevention byte
    /// inside the constraint flags, as encoders write it.
    static let hevcSPS = Data([0x42, 0x01, 0x01, 0x01, 0x60, 0x00, 0x00, 0x00, 0x90, 0x00, 0x00, 0x03, 0x00, 0x00, 0x00, 180, 0xA0])
    static let h264SPS = Data([0x67, 100, 0x00, 52, 0xAC])

    @Test("Profile and level come from the SPS")
    func profileAndLevel() throws {
        let hevc = try #require(StreamProfile.read(parameterSets: [Data([0x40, 0x01, 0x0C]), Self.hevcSPS, Data([0x44, 0x01, 0xC1])], codec: .hevc))
        #expect(hevc == StreamProfile(profile: "Main", levelIDC: 180, level: "6.0"))
        let h264 = try #require(StreamProfile.read(parameterSets: [Self.h264SPS, Data([0x68, 0xEE])], codec: .h264))
        #expect(h264 == StreamProfile(profile: "High", levelIDC: 52, level: "5.2"))
        #expect(StreamProfile.read(parameterSets: [Data([0x44, 0x01])], codec: .hevc) == nil)
        #expect(StreamProfile.read(parameterSets: [Data([0x42, 0x01, 0x01])], codec: .hevc) == nil)
    }
}

@Suite("Tile layout (plan B)")
struct TileLayoutTests {
    @Test("Two strips of 2048×2304 cover 4096×2304")
    func twoStrips() {
        let strips = TileLayout.strips(width: 4096, height: 2304, count: 2)
        #expect(strips == [TileRect(x: 0, y: 0, width: 2048, height: 2304), TileRect(x: 2048, y: 0, width: 2048, height: 2304)])
    }

    @Test("Strips cover the frame exactly once, with even widths", arguments: [(64, 8, 1), (64, 8, 2), (70, 6, 3), (102, 4, 4), (98, 2, 3)])
    func coverage(width: Int, height: Int, count: Int) {
        let strips = TileLayout.strips(width: width, height: height, count: count)
        #expect(strips.count == count)
        #expect(TileLayout.coversExactly(strips, width: width, height: height))
        #expect(strips.dropLast().allSatisfy { $0.width % 2 == 0 })
    }

    @Test("Overlaps, holes and rectangles outside the frame are caught")
    func badLayouts() {
        #expect(!TileLayout.coversExactly([TileRect(x: 0, y: 0, width: 5, height: 2), TileRect(x: 4, y: 0, width: 4, height: 2)], width: 8, height: 2))
        #expect(!TileLayout.coversExactly([TileRect(x: 0, y: 0, width: 3, height: 2), TileRect(x: 4, y: 0, width: 4, height: 2)], width: 8, height: 2))
        #expect(!TileLayout.coversExactly([TileRect(x: 0, y: 0, width: 9, height: 2)], width: 8, height: 2))
    }
}

@Suite("Ordered frames from the encoders")
struct OrderedFramesTests {
    func frame(_ index: Int) -> TiledFrame {
        TiledFrame(index: index, captureTime: UInt64(index), frames: [], encoded: [])
    }

    @Test("Frames finished out of order come back in order")
    func order() throws {
        let queue = OrderedFrames()
        for _ in 0..<4 { queue.markSubmitted() }
        #expect(queue.inFlight == 4)
        queue.deliver(1, .success(frame(1)))
        queue.deliver(2, .success(frame(2)))
        #expect(queue.takeReady().isEmpty, "o quadro 0 ainda não saiu")
        #expect(queue.inFlight == 2)
        queue.deliver(0, .success(frame(0)))
        let ready = try queue.takeReady().map { try $0.get().index }
        #expect(ready == [0, 1, 2])
        #expect(queue.inFlight == 1)
        queue.deliver(3, .failure(CodecError.noOutput))
        let last = queue.takeReady()
        #expect(last.count == 1)
        #expect(throws: CodecError.noOutput) { try last[0].get() }
        #expect(queue.taken == 4)
        #expect(queue.inFlight == 0)
    }
}

@Suite("Synthetic frames")
struct SyntheticFramesTests {
    @Test("Frames scroll, then stay still, and are the same every time")
    func scrollThenStill() throws {
        let source = SyntheticFrameSource(width: 320, height: 180, scrollFrames: 5)
        let pool = try #require(PixelBuffers.makePool(width: 320, height: 180))
        #expect(source.offset(for: 0) == 0)
        #expect(source.offset(for: 5) == 40)
        #expect(source.offset(for: 50) == 40)

        let first = try #require(source.frame(0, pool: pool))
        let again = try #require(source.frame(0, pool: pool))
        let scrolled = try #require(source.frame(3, pool: pool))
        let still1 = try #require(source.frame(5, pool: pool))
        let still2 = try #require(source.frame(9, pool: pool))
        #expect(PixelBuffers.psnr(first, again) == .infinity)
        #expect(PixelBuffers.psnr(still1, still2) == .infinity)
        #expect(try #require(PixelBuffers.psnr(first, scrolled)) < 30, "a rolagem muda a imagem")
    }

    @Test("A region is the same pixels as that part of the full frame")
    func region() throws {
        let source = SyntheticFrameSource(width: 320, height: 180, scrollFrames: 2)
        let fullPool = try #require(PixelBuffers.makePool(width: 320, height: 180))
        let full = try #require(source.frame(1, pool: fullPool))
        let tilePool = try #require(PixelBuffers.makePool(width: 160, height: 180))
        let rect = TileRect(x: 160, y: 0, width: 160, height: 180)
        let tile = try #require(source.frame(1, region: rect, pool: tilePool))
        let cropped = try #require(PixelBuffers.makeBuffer(from: tilePool))
        PixelBuffers.copy(rect, from: full, into: cropped)
        #expect(PixelBuffers.psnr(tile, cropped) == .infinity)
    }

    @Test("The text is not a blank page")
    func hasText() throws {
        let source = SyntheticFrameSource(width: 320, height: 180, scrollFrames: 0)
        let pool = try #require(PixelBuffers.makePool(width: 320, height: 180))
        let frame = try #require(source.frame(0, pool: pool))
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let base = try #require(CVPixelBufferGetBaseAddress(frame)).assumingMemoryBound(to: UInt8.self)
        let stride = CVPixelBufferGetBytesPerRow(frame)
        var colors = Set<UInt32>()
        for row in Swift.stride(from: 0, to: 180, by: 3) {
            for column in Swift.stride(from: 0, to: 320, by: 3) {
                let pixel = base + row * stride + column * 4
                colors.insert(UInt32(pixel[0]) | UInt32(pixel[1]) << 8 | UInt32(pixel[2]) << 16)
            }
        }
        #expect(colors.count > 20, "fundo e texto colorido: \(colors.count) cores")
    }
}
