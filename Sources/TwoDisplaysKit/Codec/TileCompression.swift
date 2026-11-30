import Compression
import Foundation

/// The lossless pieces of the screen (Phase 2, #18 measures them, #19 sends them): BGRA cells of
/// a fixed size, each compressed on its own, so the work splits across cores on both Macs and a
/// small change costs a small message.

/// The compressors measured for the lossless mode (Apple's Compression framework, on both Macs).
public enum TileCodec: String, Codable, Sendable, CaseIterable {
    /// LZ4 without the frame header (`COMPRESSION_LZ4_RAW`): the size is known from the cell.
    case lz4
    case lzfse

    var algorithm: compression_algorithm {
        switch self {
        case .lz4: COMPRESSION_LZ4_RAW
        case .lzfse: COMPRESSION_LZFSE
        }
    }
}

/// How a cell travels.
public enum TileEncoding: UInt8, Codable, Sendable {
    /// The BGRA bytes as they are (a cell that does not compress).
    case raw = 0
    case lz4 = 1
    case lzfse = 2
    /// Every pixel the same: 4 bytes.
    case solid = 3

    public init(_ codec: TileCodec) {
        switch codec {
        case .lz4: self = .lz4
        case .lzfse: self = .lzfse
        }
    }

    public var codec: TileCodec? {
        switch self {
        case .lz4: .lz4
        case .lzfse: .lzfse
        case .raw, .solid: nil
        }
    }
}

public enum TileCompressionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The bytes did not decompress into exactly the cell's size (corrupt, or a "bomb").
    case wrongSize(expected: Int, got: Int)
    case destinationTooSmall(needed: Int, capacity: Int)
    case solidNotFourBytes(Int)

    public var description: String {
        switch self {
        case .wrongSize(let expected, let got): "o pedaço descomprimiu em \(got) bytes, e não nos \(expected) esperados"
        case .destinationTooSmall(let needed, let capacity): "destino de \(capacity) bytes para \(needed)"
        case .solidNotFourBytes(let count): "cor sólida com \(count) bytes"
        }
    }
}

/// The cells of a frame, row by row; the last row and column may be smaller.
public struct TileGrid: Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var cell: Int

    public init(width: Int, height: Int, cell: Int) {
        precondition(width > 0 && height > 0 && cell > 0, "grade inválida")
        self.width = width
        self.height = height
        self.cell = cell
    }

    public var columns: Int { (width + cell - 1) / cell }
    public var rows: Int { (height + cell - 1) / cell }
    public var count: Int { columns * rows }

    public func rect(_ index: Int) -> TileRect {
        let x = (index % columns) * cell
        let y = (index / columns) * cell
        return TileRect(x: x, y: y, width: min(cell, width - x), height: min(cell, height - y))
    }

    public var rects: [TileRect] { (0..<count).map(rect) }
}

/// One compressor per thread: it keeps the scratch memory the framework needs.
public final class TileCompressor {
    public let codec: TileCodec
    private let scratch: UnsafeMutableRawPointer

    public init(codec: TileCodec) {
        self.codec = codec
        let size = max(1, compression_encode_scratch_buffer_size(codec.algorithm))
        scratch = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    }

    deinit {
        scratch.deallocate()
    }

    /// Compresses `source` into `destination`.
    /// - Returns: the compressed size, or 0 when it would not be smaller (send the cell raw).
    public func compress(_ source: UnsafeRawBufferPointer, into destination: UnsafeMutableRawBufferPointer) -> Int {
        guard let input = source.baseAddress, let output = destination.baseAddress, !source.isEmpty else { return 0 }
        // Smaller than the source, or not worth it.
        let capacity = min(destination.count, source.count - 1)
        guard capacity > 0 else { return 0 }
        return compression_encode_buffer(
            output.assumingMemoryBound(to: UInt8.self), capacity,
            input.assumingMemoryBound(to: UInt8.self), source.count,
            scratch, codec.algorithm
        )
    }
}

/// One decompressor per thread, like the compressor: without its own scratch memory the framework
/// allocates (and zeroes) one for every cell, which made a 4K frame take ~200 ms on the M2 (#18).
public final class TileDecompressor {
    public let codec: TileCodec
    private let scratch: UnsafeMutableRawPointer

    public init(codec: TileCodec) {
        self.codec = codec
        let size = max(1, compression_decode_scratch_buffer_size(codec.algorithm))
        scratch = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
    }

    deinit {
        scratch.deallocate()
    }

    /// Decompresses `source` into exactly `expected` bytes at the start of `destination`, which
    /// must hold at least one byte more: the framework stops silently at the end of the
    /// destination, so a cell that would grow past its size shows up as one byte too many.
    ///
    /// The decoder may write anywhere in `destination`, the extra byte included: it must belong
    /// to this cell alone, never be the first byte of the next one (#18).
    public func decompress(_ source: UnsafeRawBufferPointer, into destination: UnsafeMutableRawBufferPointer, expected: Int) throws {
        guard destination.count > expected else {
            throw TileCompressionError.destinationTooSmall(needed: expected + 1, capacity: destination.count)
        }
        guard let input = source.baseAddress, let output = destination.baseAddress, !source.isEmpty else {
            throw TileCompressionError.wrongSize(expected: expected, got: 0)
        }
        let written = compression_decode_buffer(
            output.assumingMemoryBound(to: UInt8.self), expected + 1,
            input.assumingMemoryBound(to: UInt8.self), source.count,
            scratch, codec.algorithm
        )
        guard written == expected else { throw TileCompressionError.wrongSize(expected: expected, got: written) }
    }

    /// Fills `count` pixels with the one BGRA color of a solid cell. The system's `memset_pattern4`:
    /// a pixel-by-pixel loop took more thread time than decoding every other cell (#18).
    public static func fillSolid(_ color: UnsafeRawBufferPointer, into destination: UnsafeMutableRawBufferPointer, pixels: Int) throws {
        guard color.count == 4, let pattern = color.baseAddress else { throw TileCompressionError.solidNotFourBytes(color.count) }
        guard destination.count >= pixels * 4, let output = destination.baseAddress else {
            throw TileCompressionError.destinationTooSmall(needed: pixels * 4, capacity: destination.count)
        }
        memset_pattern4(output, pattern, pixels * 4)
    }
}

/// Moving cells between a BGRA frame (rows of `bytesPerRow`) and a contiguous cell buffer.
public enum TileBytes {
    /// Copies `rect` of the frame into `destination`, row after row (`rect.width * 4` bytes each).
    public static func extract(_ rect: TileRect, from base: UnsafeRawPointer, bytesPerRow: Int, into destination: UnsafeMutableRawPointer) {
        let rowBytes = rect.width * 4
        for row in 0..<rect.height {
            memcpy(destination + row * rowBytes, base + (rect.y + row) * bytesPerRow + rect.x * 4, rowBytes)
        }
    }

    /// The one color of a cell whose pixels are all the same, or nil. The cell equals itself
    /// shifted by one pixel exactly when every pixel is the first one: one `memcmp`.
    public static func solidColor(_ cell: UnsafeRawBufferPointer) -> UInt32? {
        guard cell.count >= 4, cell.count % 4 == 0, let base = cell.baseAddress else { return nil }
        guard cell.count == 4 || memcmp(base, base + 4, cell.count - 4) == 0 else { return nil }
        return cell.loadUnaligned(as: UInt32.self)
    }
}
