import Foundation

/// Lossless pieces of one capture (#19). A capture may take several messages: the last one has
/// `last`, and only then the receiver shows it.
///
/// Payload, big-endian: sequence (UInt32) · capture time (UInt64) · flags (UInt8) · count
/// (UInt16) · each piece: x, y, width, height (UInt16 each) · encoding (UInt8) · length (UInt32)
/// · bytes.
///
/// The parser checks the shape (known encoding, lengths that fit and agree with the encoding);
/// the session checks the pieces against the offer (`VideoOffer.check(_: TileUpdate)`).
public struct TileUpdate: Equatable, Sendable {
    public static let headerSize = 15
    public static let tileHeaderSize = 13
    /// More pieces than this in one message is not a real update (2304 cells of 64 px in 4K).
    public static let maxTiles = 4096

    public struct Flags: OptionSet, Equatable, Sendable {
        public let rawValue: UInt8
        public init(rawValue: UInt8) { self.rawValue = rawValue }

        /// The last message of a capture: the receiver may show it now.
        public static let last = Flags(rawValue: 1 << 0)
        static let known: Flags = [.last]
    }

    public struct Tile: Equatable, Sendable {
        public var rect: TileRect
        public var encoding: TileEncoding
        public var bytes: Data

        public init(rect: TileRect, encoding: TileEncoding, bytes: Data) {
            self.rect = rect
            self.encoding = encoding
            self.bytes = bytes
        }

        /// The BGRA size of the piece.
        public var rawCount: Int { rect.width * rect.height * 4 }
    }

    public var sequence: UInt32
    /// When the screen showed it (sender's `MonotonicClock`).
    public var captureTime: UInt64
    public var flags: Flags
    public var tiles: [Tile]

    public init(sequence: UInt32, captureTime: UInt64, flags: Flags, tiles: [Tile]) {
        self.sequence = sequence
        self.captureTime = captureTime
        self.flags = flags
        self.tiles = tiles
    }

    public var isLast: Bool { flags.contains(.last) }

    /// The size on the wire.
    public var payloadSize: Int {
        Self.headerSize + tiles.reduce(0) { $0 + Self.tileHeaderSize + $1.bytes.count }
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: payloadSize)
        writer.write(sequence)
        writer.write(captureTime)
        writer.write(flags.rawValue)
        writer.write(UInt16(clamping: tiles.count))
        for tile in tiles.prefix(Int(UInt16.max)) {
            for value in [tile.rect.x, tile.rect.y, tile.rect.width, tile.rect.height] { writer.write(UInt16(clamping: value)) }
            writer.write(tile.encoding.rawValue)
            writer.write(UInt32(clamping: tile.bytes.count))
            writer.write(tile.bytes)
        }
        return writer.data
    }

    init(payload: Data) throws {
        func malformed(_ detail: String) -> ProtocolError { .malformedPayload(.tileUpdate, detail) }
        var reader = ByteReader(payload)
        do {
            sequence = try reader.readUInt32()
            captureTime = try reader.readUInt64()
            flags = Flags(rawValue: try reader.readUInt8())
            guard Flags.known.isSuperset(of: flags) else { throw malformed("flags \(flags.rawValue)") }
            let count = Int(try reader.readUInt16())
            guard (1...Self.maxTiles).contains(count) else { throw malformed("\(count) pedaços") }
            var tiles: [Tile] = []
            tiles.reserveCapacity(count)
            for _ in 0..<count {
                let rect = TileRect(x: Int(try reader.readUInt16()), y: Int(try reader.readUInt16()), width: Int(try reader.readUInt16()), height: Int(try reader.readUInt16()))
                guard rect.width > 0, rect.height > 0 else { throw malformed("pedaço vazio") }
                let rawEncoding = try reader.readUInt8()
                guard let encoding = TileEncoding(rawValue: rawEncoding) else { throw malformed("codificação \(rawEncoding)") }
                let length = Int(try reader.readUInt32())
                let rawCount = rect.width * rect.height * 4
                switch encoding {
                case .solid: guard length == 4 else { throw malformed("cor sólida com \(length) bytes") }
                case .raw: guard length == rawCount else { throw malformed("pedaço bruto com \(length) bytes, esperado \(rawCount)") }
                case .lz4, .lzfse: guard length > 0, length < rawCount else { throw malformed("pedaço comprimido com \(length) bytes para \(rawCount)") }
                }
                tiles.append(Tile(rect: rect, encoding: encoding, bytes: try reader.readBytes(length)))
            }
            guard reader.remaining == 0 else { throw malformed("\(reader.remaining) bytes sobrando") }
            self.tiles = tiles
        } catch ProtocolError.truncated {
            throw malformed("truncado")
        }
    }
}

/// The sender's check of the receiver's screen, once it is still (#19): a hash per cell of what
/// the receiver must have after `sequence`.
///
/// Payload, big-endian: sequence (UInt32) · cell (UInt16) · count (UInt32) · hashes (UInt64 each).
public struct VerifyRequest: Equatable, Sendable {
    public var sequence: UInt32
    public var cell: Int
    public var hashes: [UInt64]

    public init(sequence: UInt32, cell: Int, hashes: [UInt64]) {
        self.sequence = sequence
        self.cell = cell
        self.hashes = hashes
    }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: 10 + hashes.count * 8)
        writer.write(sequence)
        writer.write(UInt16(clamping: cell))
        writer.write(UInt32(clamping: hashes.count))
        for hash in hashes { writer.write(hash) }
        return writer.data
    }

    init(payload: Data) throws {
        var reader = ByteReader(payload)
        do {
            sequence = try reader.readUInt32()
            cell = Int(try reader.readUInt16())
            let count = Int(try reader.readUInt32())
            guard VideoOffer.losslessCells.contains(cell), count > 0, reader.remaining == count * 8 else {
                throw ProtocolError.malformedPayload(.verify, "célula \(cell), \(count) hashes, \(reader.remaining) bytes")
            }
            hashes = try (0..<count).map { _ in try reader.readUInt64() }
        } catch ProtocolError.truncated {
            throw ProtocolError.malformedPayload(.verify, "truncado")
        }
    }
}

/// The receiver's answer: how many cells differ from the sender's hashes.
public struct VerifyResult: Equatable, Sendable {
    public static let size = 16

    public var sequence: UInt32
    public var cells: Int
    public var mismatched: Int
    /// The first cell that differs, or -1.
    public var firstMismatch: Int

    public init(sequence: UInt32, cells: Int, mismatched: Int, firstMismatch: Int) {
        self.sequence = sequence
        self.cells = cells
        self.mismatched = mismatched
        self.firstMismatch = firstMismatch
    }

    public var isExact: Bool { mismatched == 0 }

    func encoded() -> Data {
        var writer = ByteWriter(capacity: Self.size)
        writer.write(sequence)
        writer.write(UInt32(clamping: cells))
        writer.write(UInt32(clamping: mismatched))
        writer.write(UInt32(bitPattern: Int32(clamping: firstMismatch)))
        return writer.data
    }

    init(payload: Data) throws {
        guard payload.count == Self.size else {
            throw ProtocolError.malformedPayload(.verifyResult, "\(payload.count) bytes, esperado \(Self.size)")
        }
        var reader = ByteReader(payload)
        sequence = try reader.readUInt32()
        cells = Int(try reader.readUInt32())
        mismatched = Int(try reader.readUInt32())
        firstMismatch = Int(Int32(bitPattern: try reader.readUInt32()))
        guard mismatched <= cells, firstMismatch >= -1, firstMismatch < max(cells, 1) else {
            throw ProtocolError.malformedPayload(.verifyResult, "\(mismatched) de \(cells), primeira \(firstMismatch)")
        }
    }
}

/// The hash of each cell of a BGRA picture (FNV-1a over 8-byte words, row by row): the same on
/// both Macs (little-endian), cheap, and only to tell a difference, not to protect anything.
public enum CellHash {
    public static func hashes(_ base: UnsafeRawPointer, bytesPerRow: Int, grid: TileGrid) -> [UInt64] {
        (0..<grid.count).map { hash(base, bytesPerRow: bytesPerRow, rect: grid.rect($0)) }
    }

    public static func hash(_ base: UnsafeRawPointer, bytesPerRow: Int, rect: TileRect) -> UInt64 {
        var value: UInt64 = 0xCBF2_9CE4_8422_2325
        let rowBytes = rect.width * 4
        for row in 0..<rect.height {
            let start = base + (rect.y + row) * bytesPerRow + rect.x * 4
            var offset = 0
            while offset + 8 <= rowBytes {
                value = (value ^ start.loadUnaligned(fromByteOffset: offset, as: UInt64.self)) &* 0x0000_0100_0000_01B3
                offset += 8
            }
            while offset < rowBytes {
                value = (value ^ UInt64(start.load(fromByteOffset: offset, as: UInt8.self))) &* 0x0000_0100_0000_01B3
                offset += 1
            }
        }
        return value
    }
}
