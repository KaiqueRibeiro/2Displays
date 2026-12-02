import Foundation

/// The message frame on the TCP stream, big-endian:
///
///     magic (UInt32, "2DSP") · version (UInt16) · type (UInt16) · length (UInt32) · payload
///
/// The header is checked before the payload arrives, so a huge length is refused without
/// buffering anything.
public enum Wire {
    public static let magic: UInt32 = 0x3244_5350  // "2DSP"
    public static let version: UInt16 = 1
    public static let headerSize = 12
}

public enum MessageType: UInt16, CaseIterable, Sendable, Codable {
    case hello = 1
    case ping = 2
    case pong = 3
    case stats = 4
    case probeData = 5

    // Video (issue #3).
    case videoFrame = 16
    case keyframeRequest = 17
    // Lossless pieces (#19).
    case tileUpdate = 18
    // The receiver confirms each frame on arrival (#9): the sender's measure of its queue.
    case frameAck = 19
    // The pixel-for-pixel check of a still screen (#19): the sender's hashes, the receiver's answer.
    case verify = 20
    case verifyResult = 21

    // Pairing (#10): the key exchange and its confirmation, on the receiver's pairing listener.
    case pairing = 32

    // The overlay (#11): the sender's numbers of each second, and show/hide from the MacBook.
    case senderStats = 33
    case overlay = 34

    /// The largest payload accepted for this type.
    public var maximumPayload: UInt32 {
        switch self {
        case .hello, .pairing, .senderStats: 4 * 1024
        case .overlay: 256
        case .ping, .pong, .keyframeRequest, .frameAck, .verifyResult: 64
        case .stats: 1024 * 1024
        case .probeData: 4 * 1024 * 1024
        // A 4096×2304 key frame at 50 Mbps is around 1–2 MB.
        case .videoFrame: 16 * 1024 * 1024
        // The sender aims at 2 MB: on one connection, a big message holds back everything behind it.
        case .tileUpdate: 4 * 1024 * 1024
        // A hash per cell: 36,864 cells of 16 px in 4K.
        case .verify: 512 * 1024
        }
    }

    /// Types known to the parser but not handled yet (none since #19).
    public var isReserved: Bool {
        false
    }
}

public enum ProtocolError: Error, Equatable, Sendable, CustomStringConvertible {
    case badMagic(UInt32)
    case unsupportedVersion(UInt16)
    case unknownType(UInt16)
    case tooLarge(type: UInt16, length: UInt32, limit: UInt32)
    case truncated
    case trailingBytes(Int)
    case reservedType(MessageType)
    case malformedPayload(MessageType, String)

    public var description: String {
        switch self {
        case .badMagic(let value): "magic inválido: 0x\(String(value, radix: 16))"
        case .unsupportedVersion(let version): "versão do protocolo não suportada: \(version)"
        case .unknownType(let type): "tipo de mensagem desconhecido: \(type)"
        case .tooLarge(let type, let length, let limit): "mensagem do tipo \(type) com \(length) bytes, acima do limite de \(limit)"
        case .truncated: "mensagem truncada"
        case .trailingBytes(let count): "\(count) bytes sobrando depois da mensagem"
        case .reservedType(let type): "tipo \(type) reservado para a Fase 1"
        case .malformedPayload(let type, let detail): "conteúdo inválido em \(type): \(detail)"
        }
    }
}

/// One message on the wire: its type and its raw payload.
public struct Frame: Equatable, Sendable {
    public var type: MessageType
    public var payload: Data

    public init(type: MessageType, payload: Data) {
        self.type = type
        self.payload = payload
    }

    public func encoded() -> Data {
        var writer = ByteWriter(capacity: Wire.headerSize + payload.count)
        writer.write(Wire.magic)
        writer.write(Wire.version)
        writer.write(type.rawValue)
        writer.write(UInt32(payload.count))
        writer.write(payload)
        return writer.data
    }

    /// Decodes exactly one frame: no missing and no extra bytes.
    public static func decode(_ data: Data) throws -> Frame {
        var decoder = FrameDecoder()
        decoder.append(data)
        guard let frame = try decoder.next() else { throw ProtocolError.truncated }
        guard decoder.bufferedByteCount == 0 else { throw ProtocolError.trailingBytes(decoder.bufferedByteCount) }
        return frame
    }

    /// Validates a header and returns the type and payload length.
    static func parseHeader(_ reader: inout ByteReader) throws -> (MessageType, UInt32) {
        let magic = try reader.readUInt32()
        guard magic == Wire.magic else { throw ProtocolError.badMagic(magic) }
        let version = try reader.readUInt16()
        guard version == Wire.version else { throw ProtocolError.unsupportedVersion(version) }
        let rawType = try reader.readUInt16()
        guard let type = MessageType(rawValue: rawType) else { throw ProtocolError.unknownType(rawType) }
        let length = try reader.readUInt32()
        guard length <= type.maximumPayload else {
            throw ProtocolError.tooLarge(type: rawType, length: length, limit: type.maximumPayload)
        }
        return (type, length)
    }
}

/// Splits a byte stream into frames, whatever the chunk boundaries.
///
/// After an error the stream is unusable: the caller closes the connection.
public struct FrameDecoder: Sendable {
    private var buffer = Data()
    private var readIndex = 0
    private var pending: (MessageType, UInt32)?

    public init() {}

    public var bufferedByteCount: Int { buffer.count - readIndex }

    public mutating func append(_ data: Data) {
        buffer.append(data)
    }

    /// The next complete frame, or nil while more bytes are needed.
    public mutating func next() throws -> Frame? {
        if pending == nil {
            guard bufferedByteCount >= Wire.headerSize else { return nil }
            var reader = ByteReader(buffer.subdata(in: (buffer.startIndex + readIndex)..<(buffer.startIndex + readIndex + Wire.headerSize)))
            pending = try Frame.parseHeader(&reader)
            readIndex += Wire.headerSize
        }
        guard let (type, length) = pending, bufferedByteCount >= Int(length) else { return nil }
        let start = buffer.startIndex + readIndex
        let payload = buffer.subdata(in: start..<(start + Int(length)))
        readIndex += Int(length)
        pending = nil
        compactIfNeeded()
        return Frame(type: type, payload: payload)
    }

    /// Throws `truncated` when the stream ended in the middle of a frame.
    public func finish() throws {
        if pending != nil || bufferedByteCount > 0 { throw ProtocolError.truncated }
    }

    private mutating func compactIfNeeded() {
        if readIndex == buffer.count {
            buffer.removeAll(keepingCapacity: true)
            readIndex = 0
        } else if readIndex > 1 << 20 && readIndex > buffer.count / 2 {
            buffer.removeSubrange(buffer.startIndex..<(buffer.startIndex + readIndex))
            readIndex = 0
        }
    }
}
