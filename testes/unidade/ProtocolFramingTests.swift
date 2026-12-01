import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

@Suite("Message framing")
struct ProtocolFramingTests {
    static let samples: [Message] = [
        .hello(FakeSystem.sender()),
        .ping(Ping(sequence: 7, sentAt: 123_456_789)),
        .pong(Pong(sequence: 7, pingSentAt: 123_456_789, receivedAt: 999_000_111, sentAt: 999_000_222)),
        .stats(ReceiverReport(
            phase: .video, messages: 2, bytes: 104_166, firstArrivalAt: 10, firstMessageBytes: 52_083, lastArrivalAt: 20,
            arrivals: [.init(sequence: 0, sentAt: 1, arrivedAt: 10), .init(sequence: 1, sentAt: 2, arrivedAt: 20)]
        )),
        .probeData(ProbeData(phase: .throughput, sequence: 42, sentAt: 5, isLast: false, totalPayload: 1000)),
        .probeData(ProbeData(phase: .video, sequence: 1, sentAt: 6, isLast: true, paddingCount: 0)),
        .videoFrame(VideoFrame(
            tile: 1, tileCount: 2, codec: .hevc, flags: [.keyFrame, .last], sequence: 7, captureTime: 123,
            rect: TileRect(x: 2048, y: 0, width: 2048, height: 2304),
            parameterSets: [Data([0x40, 0x01, 1]), Data([0x42, 0x01, 2]), Data([0x44, 0x01, 3])],
            nalUnits: NALUnits.join([Data([0x26, 0x01, 9, 9]), Data([0x02, 0x01, 8])])
        )),
        .videoFrame(VideoFrame(codec: .h264, flags: [], sequence: 8, captureTime: 456, rect: TileRect(x: 0, y: 0, width: 640, height: 360), parameterSets: [], nalUnits: NALUnits.join([Data([0x41, 7])]))),
        .keyframeRequest(KeyframeRequest(lastDecoded: 41)),
        .frameAck(FrameAck(sequence: 9, arrivedAt: 987_654_321)),
        .hello(Hello(role: .sender, probeVersion: "teste", osVersion: "macOS fictício", architecture: "arm64", system: nil, video: VideoOffer(codec: .hevc, width: 4096, height: 2304))),
        .stats(ReceiverReport(
            phase: .session, messages: 1, bytes: 50_000,
            arrivals: [.init(sequence: 3, sentAt: 1, arrivedAt: 10, decodedAt: 14, displayedAt: 20)],
            decoder: .init(usingHardware: true, decodeMilliseconds: nil, framesDecoded: 1, errors: [], keyframeRequests: 0)
        )),
        .senderStats(OverlaySamples.senderStats(megabits: 12.5, interface: "Wi-Fi (en0)")),
        .senderStats(OverlaySamples.senderStats(megabits: 0, interface: nil)),
        .overlay(OverlayCommand(show: true)),
        .overlay(OverlayCommand(show: false)),
        .tileUpdate(TileUpdate(sequence: 7, captureTime: 123, flags: .last, tiles: [
            .init(rect: TileRect(x: 0, y: 0, width: 64, height: 64), encoding: .solid, bytes: Data([0x1E, 0x1E, 0x1E, 0xFF])),
            .init(rect: TileRect(x: 64, y: 0, width: 1, height: 1), encoding: .raw, bytes: Data([1, 2, 3, 0xFF])),
            .init(rect: TileRect(x: 128, y: 0, width: 64, height: 64), encoding: .lz4, bytes: Data([0x1F, 0x00, 0x01])),
        ])),
        .tileUpdate(TileUpdate(sequence: 8, captureTime: 124, flags: [], tiles: [.init(rect: TileRect(x: 0, y: 64, width: 64, height: 64), encoding: .lzfse, bytes: Data([9, 9]))])),
        .verify(VerifyRequest(sequence: 8, cell: 64, hashes: [1, 2, .max])),
        .verifyResult(VerifyResult(sequence: 8, cells: 3, mismatched: 1, firstMismatch: 2)),
        .verifyResult(VerifyResult(sequence: 9, cells: 3, mismatched: 0, firstMismatch: -1)),
    ]

    @Test("Each message type survives the round trip", arguments: samples)
    func roundTrip(_ message: Message) throws {
        let frame = try Frame.decode(try message.encoded())
        #expect(frame.type == message.type)
        #expect(try Message(frame: frame) == message)
    }

    @Test("The header is magic, version, type and length, big-endian")
    func headerLayout() throws {
        let data = try Message.ping(Ping(sequence: 1, sentAt: 2)).encoded()
        #expect(Array(data.prefix(4)) == Array("2DSP".utf8))
        #expect(Array(data[4..<6]) == [0, 1])  // version 1
        #expect(Array(data[6..<8]) == [0, 2])  // ping
        #expect(Array(data[8..<12]) == [0, 0, 0, 12])  // payload length
        #expect(data.count == Wire.headerSize + Ping.size)
    }

    @Test("The decoder finds every message whatever the chunk boundaries")
    func chunkBoundaries() throws {
        var stream = Data()
        for message in Self.samples { stream.append(try message.encoded()) }

        for chunkSize in [1, 3, 12, 13, 1000, stream.count] {
            var decoder = FrameDecoder()
            var decoded: [Message] = []
            var offset = 0
            while offset < stream.count {
                let end = min(offset + chunkSize, stream.count)
                decoder.append(stream.subdata(in: offset..<end))
                while let frame = try decoder.next() { decoded.append(try Message(frame: frame)) }
                offset = end
            }
            #expect(decoded == Self.samples, "pedaços de \(chunkSize) bytes")
            try decoder.finish()
        }
    }

    @Test("A probe message has exactly the size being simulated")
    func probeDataSize() throws {
        let frameBytes = NetworkProbeConfiguration.frameBytes(megabits: 25, frameRate: 60)
        #expect(frameBytes == 52_083)
        let message = Message.probeData(ProbeData(phase: .video, sequence: 0, sentAt: 0, isLast: false, totalPayload: frameBytes - Wire.headerSize))
        #expect(try message.encoded().count == frameBytes)
    }

    @Test("Since the lossless mode (#19), no type is only reserved: every known type is handled")
    func noReservedTypes() {
        #expect(MessageType.allCases.filter(\.isReserved).isEmpty)
    }
}

extension Message: CustomTestStringConvertible {
    public var testDescription: String { "\(type)" }
}
