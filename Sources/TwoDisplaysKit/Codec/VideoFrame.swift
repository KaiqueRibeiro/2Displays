import Foundation

/// One encoded frame of one tile, as it goes on the wire and into the stream files.
///
/// Payload, big-endian: tile (UInt8) · tile count (UInt8) · codec (UInt8) · flags (UInt8) ·
/// sequence (UInt32) · capture time (UInt64) · tile x, y, width, height (UInt16 each) ·
/// parameter set count (UInt8) and each set (UInt16 length + bytes) · NAL units, length-prefixed.
public struct VideoFrame: Equatable, Sendable {
    public static let headerSize = 25

    public struct Flags: OptionSet, Equatable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        public static let keyFrame = Flags(rawValue: 1 << 0)
        /// The last frame of a live run: the receiver answers with its report.
        public static let last = Flags(rawValue: 1 << 1)
        static let known: Flags = [.keyFrame, .last]
    }

    public var tile: UInt8
    public var tileCount: UInt8
    public var codec: VideoCodec
    public var flags: Flags
    public var sequence: UInt32
    /// When the sender started this frame (sender's `MonotonicClock`).
    public var captureTime: UInt64
    public var rect: TileRect
    /// VPS/SPS/PPS (HEVC) or SPS/PPS (H.264), on key frames.
    public var parameterSets: [Data]
    /// Length-prefixed NAL units (`NALUnits`).
    public var nalUnits: Data

    public init(tile: UInt8 = 0, tileCount: UInt8 = 1, codec: VideoCodec, flags: Flags, sequence: UInt32, captureTime: UInt64, rect: TileRect, parameterSets: [Data], nalUnits: Data) {
        self.tile = tile
        self.tileCount = tileCount
        self.codec = codec
        self.flags = flags
        self.sequence = sequence
        self.captureTime = captureTime
        self.rect = rect
        self.parameterSets = parameterSets
        self.nalUnits = nalUnits
    }

    public var isKeyFrame: Bool { flags.contains(.keyFrame) }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.headerSize + parameterSets.reduce(0) { $0 + $1.count + 2 } + nalUnits.count)
        writer.write(tile)
        writer.write(tileCount)
        writer.write(codec.wireValue)
        writer.write(flags.rawValue)
        writer.write(sequence)
        writer.write(captureTime)
        for value in [rect.x, rect.y, rect.width, rect.height] { writer.write(UInt16(clamping: value)) }
        writer.write(UInt8(clamping: parameterSets.count))
        for set in parameterSets.prefix(255) {
            writer.write(UInt16(clamping: set.count))
            writer.write(set.prefix(Int(UInt16.max)))
        }
        writer.write(nalUnits)
        return writer.data
    }

    init(payload: Data) throws {
        var reader = ByteReader(payload)
        do {
            tile = try reader.readUInt8()
            tileCount = try reader.readUInt8()
            guard tileCount >= 1, tile < tileCount else { throw ProtocolError.malformedPayload(.videoFrame, "faixa \(tile) de \(tileCount)") }
            let rawCodec = try reader.readUInt8()
            guard let codec = VideoCodec(wireValue: rawCodec) else { throw ProtocolError.malformedPayload(.videoFrame, "codec \(rawCodec)") }
            self.codec = codec
            flags = Flags(rawValue: try reader.readUInt8())
            guard Flags.known.isSuperset(of: flags) else { throw ProtocolError.malformedPayload(.videoFrame, "flags \(flags.rawValue)") }
            sequence = try reader.readUInt32()
            captureTime = try reader.readUInt64()
            rect = TileRect(x: Int(try reader.readUInt16()), y: Int(try reader.readUInt16()), width: Int(try reader.readUInt16()), height: Int(try reader.readUInt16()))
            guard rect.width > 0, rect.height > 0 else { throw ProtocolError.malformedPayload(.videoFrame, "faixa vazia") }
            let count = Int(try reader.readUInt8())
            var sets: [Data] = []
            for _ in 0..<count {
                let length = Int(try reader.readUInt16())
                guard length > 0 else { throw ProtocolError.malformedPayload(.videoFrame, "parâmetro vazio") }
                sets.append(try reader.readBytes(length))
            }
            parameterSets = sets
            nalUnits = try reader.readBytes(reader.remaining)
        } catch ProtocolError.truncated {
            throw ProtocolError.malformedPayload(.videoFrame, "truncado")
        }
    }
}

/// The receiver got a frame (#9), sent as soon as it arrives, before decoding. The bytes the
/// sender sent and the receiver has not confirmed yet are the real queue: the network, the
/// kernel's TCP buffers and Network.framework's own, together.
public struct FrameAck: Equatable, Sendable {
    public static let size = 12

    public var sequence: UInt32
    /// When it arrived (receiver clock).
    public var arrivedAt: UInt64

    public init(sequence: UInt32, arrivedAt: UInt64) {
        self.sequence = sequence
        self.arrivedAt = arrivedAt
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.size)
        writer.write(sequence)
        writer.write(arrivedAt)
        return writer.data
    }

    init(payload: Data) throws {
        guard payload.count == Self.size else {
            throw ProtocolError.malformedPayload(.frameAck, "\(payload.count) bytes, esperado \(Self.size)")
        }
        var reader = ByteReader(payload)
        sequence = try reader.readUInt32()
        arrivedAt = try reader.readUInt64()
    }
}

/// Asks the sender for a key frame (the receiver lost the reference, or just joined).
public struct KeyframeRequest: Equatable, Sendable {
    public static let size = 4

    /// The last sequence the receiver decoded (0 when none).
    public var lastDecoded: UInt32

    public init(lastDecoded: UInt32) {
        self.lastDecoded = lastDecoded
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.size)
        writer.write(lastDecoded)
        return writer.data
    }

    init(payload: Data) throws {
        guard payload.count == Self.size else {
            throw ProtocolError.malformedPayload(.keyframeRequest, "\(payload.count) bytes, esperado \(Self.size)")
        }
        var reader = ByteReader(payload)
        lastDecoded = try reader.readUInt32()
    }
}
