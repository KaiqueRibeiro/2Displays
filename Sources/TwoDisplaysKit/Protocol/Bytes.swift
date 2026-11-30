import Foundation

/// Writes big-endian integers and raw bytes.
public struct ByteWriter: Sendable {
    public private(set) var data: Data

    public init(capacity: Int = 0) {
        data = Data()
        data.reserveCapacity(capacity)
    }

    public mutating func write(_ value: UInt8) {
        data.append(value)
    }

    public mutating func write(_ value: UInt16) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    public mutating func write(_ value: UInt32) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    public mutating func write(_ value: UInt64) {
        withUnsafeBytes(of: value.bigEndian) { data.append(contentsOf: $0) }
    }

    public mutating func write(_ bytes: Data) {
        data.append(bytes)
    }

    /// Appends `count` zero bytes (padding of the probe messages).
    public mutating func writeZeros(_ count: Int) {
        data.append(Data(count: count))
    }
}

/// Reads big-endian integers and raw bytes, throwing `ProtocolError.truncated` past the end.
public struct ByteReader: Sendable {
    private let data: Data
    private var offset: Int

    public init(_ data: Data) {
        self.data = data
        offset = data.startIndex
    }

    public var remaining: Int { data.endIndex - offset }

    public mutating func readUInt8() throws -> UInt8 {
        try need(1)
        defer { offset += 1 }
        return data[offset]
    }

    public mutating func readUInt16() throws -> UInt16 {
        UInt16(try readInteger(2))
    }

    public mutating func readUInt32() throws -> UInt32 {
        UInt32(try readInteger(4))
    }

    public mutating func readUInt64() throws -> UInt64 {
        try readInteger(8)
    }

    public mutating func readBytes(_ count: Int) throws -> Data {
        try need(count)
        defer { offset += count }
        return data.subdata(in: offset..<(offset + count))
    }

    public mutating func skip(_ count: Int) throws {
        try need(count)
        offset += count
    }

    private mutating func readInteger(_ size: Int) throws -> UInt64 {
        try need(size)
        var value: UInt64 = 0
        for index in offset..<(offset + size) {
            value = value << 8 | UInt64(data[index])
        }
        offset += size
        return value
    }

    private func need(_ count: Int) throws {
        guard count >= 0, remaining >= count else { throw ProtocolError.truncated }
    }
}
