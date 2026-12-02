import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// The parser faces whatever arrives on the network: it refuses bad input with an error, never
/// crashes and never buffers a payload larger than the limit of its type.
@Suite("Protocol parser refuses bad input")
struct ProtocolParserSecurityTests {
    func header(magic: UInt32 = Wire.magic, version: UInt16 = Wire.version, type: UInt16, length: UInt32) -> Data {
        var writer = ByteWriter()
        writer.write(magic)
        writer.write(version)
        writer.write(type)
        writer.write(length)
        return writer.data
    }

    @Test("A length above the type's limit is refused from the header alone")
    func tooLarge() {
        for type in MessageType.allCases {
            var decoder = FrameDecoder()
            decoder.append(header(type: type.rawValue, length: type.maximumPayload + 1))
            #expect(throws: ProtocolError.tooLarge(type: type.rawValue, length: type.maximumPayload + 1, limit: type.maximumPayload)) {
                try decoder.next()
            }
        }
        var decoder = FrameDecoder()
        decoder.append(header(type: MessageType.ping.rawValue, length: .max))
        #expect(throws: ProtocolError.self) { try decoder.next() }
    }

    @Test("A wrong magic is refused")
    func badMagic() {
        #expect(throws: ProtocolError.badMagic(0x4854_5450)) {
            try Frame.decode(header(magic: 0x4854_5450, type: 2, length: 0))  // "HTTP"
        }
    }

    @Test("Another protocol version is refused")
    func wrongVersion() {
        #expect(throws: ProtocolError.unsupportedVersion(2)) {
            try Frame.decode(header(version: 2, type: 2, length: 0))
        }
    }

    @Test("An unknown type is refused")
    func unknownType() {
        for type: UInt16 in [0, 6, 15, 22, 999, .max] {
            #expect(throws: ProtocolError.unknownType(type)) {
                try Frame.decode(header(type: type, length: 0))
            }
        }
    }

    @Test("A truncated message is refused, and so are extra bytes")
    func truncated() throws {
        let full = try Message.ping(Ping(sequence: 1, sentAt: 2)).encoded()
        for length in [0, 1, 11, 12, full.count - 1] {
            #expect(throws: ProtocolError.truncated) { try Frame.decode(full.prefix(length)) }
        }
        #expect(throws: ProtocolError.trailingBytes(1)) { try Frame.decode(full + Data([0])) }

        var decoder = FrameDecoder()
        decoder.append(full.prefix(20))
        #expect(try decoder.next() == nil)
        #expect(throws: ProtocolError.truncated) { try decoder.finish() }
    }

    @Test("Payloads with the wrong shape are refused")
    func malformedPayloads() {
        let cases: [(MessageType, Data)] = [
            (.ping, Data(count: 11)),
            (.ping, Data(count: 13)),
            (.pong, Data(count: 27)),
            (.probeData, Data(count: 13)),
            (.probeData, Data([9] + Array(repeating: 0, count: 13))),  // phase 9
            (.probeData, Data([1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 7])),  // flags 7
            (.hello, Data("{não é json".utf8)),
            (.hello, Data(#"{"role":"intruso"}"#.utf8)),
            // A video offer with an unknown codec.
            (.hello, Data(#"{"architecture":"arm64","osVersion":"x","probeVersion":"x","role":"sender","video":{"codec":"vp9","frameRate":60,"height":2304,"tiles":1,"width":4096}}"#.utf8)),
            (.stats, Data("[]".utf8)),
            (.frameAck, Data(count: 11)),
            (.frameAck, Data(count: 13)),
        ]
        for (type, payload) in cases {
            #expect(throws: ProtocolError.self, "\(type) com \(payload.count) bytes") {
                try Message(frame: Frame(type: type, payload: payload))
            }
        }
    }

    @Test("A message too large for its type is not even sent")
    func oversizedOutgoing() {
        let huge = Message.probeData(ProbeData(phase: .throughput, sequence: 0, sentAt: 0, isLast: false, paddingCount: Int(MessageType.probeData.maximumPayload)))
        #expect(throws: ProtocolError.self) { try huge.encoded() }
    }

    @Test("Random bytes never crash the decoder (fixed seed)")
    func fuzzRandomBytes() {
        var random = SeededGenerator(seed: 0x7E1A_0002)
        for _ in 0..<3_000 {
            let count = Int.random(in: 0...200, using: &random)
            let bytes = Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &random) })
            exercise(bytes, chunk: Int.random(in: 1...64, using: &random))
        }
    }

    @Test("Valid messages with flipped bytes never crash the decoder (fixed seed)")
    func fuzzMutations() throws {
        var random = SeededGenerator(seed: 0x7E1A_0003)
        var valid: [Data] = []
        for message in [Message.hello(FakeSystem.sender()), .ping(Ping(sequence: 1, sentAt: 2)), .pong(Pong(sequence: 1, pingSentAt: 2, receivedAt: 3, sentAt: 4)), .probeData(ProbeData(phase: .video, sequence: 3, sentAt: 4, isLast: true, paddingCount: 40)), .stats(ReceiverReport(phase: .throughput, messages: 1, bytes: 2))] {
            valid.append(try message.encoded())
        }
        for _ in 0..<3_000 {
            var bytes = valid[Int.random(in: 0..<valid.count, using: &random)]
            for _ in 0..<Int.random(in: 1...4, using: &random) {
                let index = Int.random(in: 0..<bytes.count, using: &random)
                bytes[bytes.startIndex + index] = UInt8.random(in: 0...255, using: &random)
            }
            exercise(bytes, chunk: Int.random(in: 1...64, using: &random))
        }
    }

    /// Feeds the bytes in chunks; any outcome but a crash or a non-protocol error is fine.
    private func exercise(_ bytes: Data, chunk: Int) {
        var decoder = FrameDecoder()
        var offset = 0
        do {
            while offset < bytes.count {
                let end = min(offset + chunk, bytes.count)
                decoder.append(bytes.subdata(in: offset..<end))
                offset = end
                while let frame = try decoder.next() {
                    #expect(frame.payload.count <= Int(frame.type.maximumPayload))
                    _ = try? Message(frame: frame)
                }
            }
        } catch {
            #expect(error is ProtocolError, "erro inesperado: \(error)")
        }
    }
}
