import Foundation
import Testing
import TelaExtraKit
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
        #expect(Array(data.prefix(4)) == Array("TELA".utf8))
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

    @Test("The Phase 1 types are known but not handled yet")
    func reservedTypes() throws {
        for type in MessageType.allCases where type.isReserved {
            let frame = try Frame.decode(Frame(type: type, payload: Data([1, 2, 3])).encoded())
            #expect(frame.type == type)
            #expect(throws: ProtocolError.reservedType(type)) { try Message(frame: frame) }
        }
    }
}

extension Message: CustomTestStringConvertible {
    public var testDescription: String { "\(type)" }
}
