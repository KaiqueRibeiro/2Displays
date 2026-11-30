import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// What arrives as video comes from the network: bad frames, bad parameter sets and bad NAL units
/// end in a handled error, never in a crash.
@Suite("Video frames and the decoder refuse bad input", .serialized)
struct VideoDecoderSecurityTests {
    func payload(_ bytes: [UInt8]) -> Frame {
        Frame(type: .videoFrame, payload: Data(bytes))
    }

    /// A valid header: tile 0 of 1, HEVC, key frame, sequence 0, capture 0, 0,0 640×360, no parameter sets.
    static let header: [UInt8] = [0, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0x02, 0x80, 0x01, 0x68, 0]

    @Test("Malformed video frame headers are refused")
    func malformedHeaders() {
        var cases: [[UInt8]] = []
        cases.append(Array(Self.header.prefix(10)))  // truncated
        var badTile = Self.header; badTile[0] = 1; cases.append(badTile)  // tile 1 of 1
        var noTiles = Self.header; noTiles[1] = 0; cases.append(noTiles)  // 0 tiles
        var badCodec = Self.header; badCodec[2] = 9; cases.append(badCodec)
        var badFlags = Self.header; badFlags[3] = 0x80; cases.append(badFlags)
        var emptyRect = Self.header; emptyRect[20] = 0; emptyRect[21] = 0; cases.append(emptyRect)  // width 0
        var missingSet = Self.header; missingSet[24] = 2; cases.append(missingSet + [0, 3, 1])  // promises 2 sets, has a part of 1
        var emptySet = Self.header; emptySet[24] = 1; cases.append(emptySet + [0, 0])  // a set of length 0
        for bytes in cases {
            #expect(throws: ProtocolError.self, "\(bytes)") { try Message(frame: payload(bytes)) }
        }
        #expect(throws: ProtocolError.self) { try Message(frame: Frame(type: .keyframeRequest, payload: Data([1, 2, 3]))) }
    }

    @Test("Invalid parameter sets are refused before any session")
    func invalidParameterSets() {
        #expect(throws: CodecError.self) { try VideoDecoder(codec: .hevc, parameterSets: []) }
        #expect(throws: CodecError.self) { try VideoDecoder(codec: .hevc, parameterSets: [Data([0x40, 0x01]), Data(), Data([0x44, 0x01])]) }
        var random = SeededGenerator(seed: 0x7E1A_0301)
        for _ in 0..<20 {
            let sets = (0..<3).map { _ in Data((0..<Int.random(in: 1...40, using: &random)).map { _ in UInt8.random(in: 0...255, using: &random) }) }
            #expect(throws: CodecError.self) { try VideoDecoder(codec: .hevc, parameterSets: sets) }
        }
    }

    @Test("Truncated and empty NAL units are refused before VideoToolbox reads them")
    func truncatedNAL() async throws {
        let frames = try await CodecSamples.frames(count: 2)
        let decoder = try VideoDecoder(codec: .hevc, parameterSets: frames[0].parameterSets, format: .bgra)
        _ = try decoder.decode(frames[0])

        var truncated = frames[1]
        truncated.nalUnits = truncated.nalUnits.prefix(truncated.nalUnits.count - 1)
        #expect(throws: CodecError.truncatedNAL) { try decoder.decode(truncated) }

        var empty = frames[1]
        empty.nalUnits = Data()
        #expect(throws: CodecError.self) { try decoder.decode(empty) }

        var zeroLength = frames[1]
        zeroLength.nalUnits = Data([0, 0, 0, 0])
        #expect(throws: CodecError.emptyNAL) { try decoder.decode(zeroLength) }

        var otherCodec = frames[1]
        otherCodec.codec = .h264
        #expect(throws: CodecError.self) { try decoder.decode(otherCodec) }
    }

    @Test("Garbage inside valid NAL lengths never crashes the decoder (fixed seed)")
    func fuzzNALContents() async throws {
        let frames = try await CodecSamples.frames(count: 3)
        let decoder = try VideoDecoder(codec: .hevc, parameterSets: frames[0].parameterSets, format: .nv12)
        _ = try decoder.decode(frames[0])
        var random = SeededGenerator(seed: 0x7E1A_0302)
        var errors = 0
        for _ in 0..<150 {
            var frame = frames[Int.random(in: 1...2, using: &random)]
            var units = try NALUnits.split(frame.nalUnits)
            for unit in units.indices {
                var bytes = units[unit]
                for _ in 0..<Int.random(in: 1...8, using: &random) {
                    let index = Int.random(in: 0..<bytes.count, using: &random)
                    bytes[bytes.startIndex + index] = UInt8.random(in: 0...255, using: &random)
                }
                units[unit] = bytes
            }
            frame.nalUnits = NALUnits.join(units)
            do {
                _ = try decoder.decode(frame)
            } catch {
                #expect(error is CodecError, "erro inesperado: \(error)")
                errors += 1
            }
        }
        // Still alive and usable after all that: a key frame decodes again.
        _ = try decoder.decode(frames[0])
        _ = errors
    }

    @Test("A stream file with something other than video is refused")
    func foreignStreamFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("2displays-\(UUID().uuidString).tlxv")
        defer { try? FileManager.default.removeItem(at: url) }
        try Message.ping(Ping(sequence: 1, sentAt: 2)).encoded().write(to: url)
        #expect(throws: CodecError.self) { try StreamFile.read(url) }

        try Data("não é um stream".utf8).write(to: url)
        #expect(throws: ProtocolError.self) { try StreamFile.read(url) }
    }
}
