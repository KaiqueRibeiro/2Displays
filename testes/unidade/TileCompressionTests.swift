import CoreVideo
import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit

@Suite("Lossless cells: grid and compression (#18)")
struct TileCompressionTests {
    @Test("The iMac's frame in cells of 64, 128 and 256 px; a frame that does not divide gets smaller last cells")
    func grid() {
        #expect(TileGrid(width: 4096, height: 2304, cell: 64).count == 2304)
        #expect(TileGrid(width: 4096, height: 2304, cell: 128).count == 576)
        #expect(TileGrid(width: 4096, height: 2304, cell: 256).count == 144)
        let odd = TileGrid(width: 100, height: 70, cell: 64)
        #expect(odd.columns == 2 && odd.rows == 2)
        #expect(odd.rect(0) == TileRect(x: 0, y: 0, width: 64, height: 64))
        #expect(odd.rect(3) == TileRect(x: 64, y: 64, width: 36, height: 6))
        #expect(odd.rects.reduce(0) { $0 + $1.width * $1.height } == 100 * 70)
    }

    /// A cell of fictitious code text, BGRA.
    func codeCell(_ size: Int = 128) throws -> [UInt8] {
        let buffer = try #require(PixelBuffers.makeBuffer(width: size, height: size))
        SyntheticFrameSource(width: size, height: size, scrollFrames: 0).write(frame: 0, into: buffer)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        var cell = [UInt8](repeating: 0, count: size * size * 4)
        cell.withUnsafeMutableBytes { output in
            TileBytes.extract(TileRect(x: 0, y: 0, width: size, height: size), from: CVPixelBufferGetBaseAddress(buffer)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), into: output.baseAddress!)
        }
        return cell
    }

    func compress(_ cell: [UInt8], _ codec: TileCodec) -> [UInt8] {
        var output = [UInt8](repeating: 0, count: cell.count)
        let written = cell.withUnsafeBytes { input in
            output.withUnsafeMutableBytes { TileCompressor(codec: codec).compress(input, into: $0) }
        }
        return Array(output.prefix(written))
    }

    @Test("Code text compresses and comes back byte for byte", arguments: TileCodec.allCases)
    func roundTrip(_ codec: TileCodec) throws {
        let cell = try codeCell()
        let packed = compress(cell, codec)
        #expect(!packed.isEmpty)
        #expect(packed.count < cell.count / 2, "\(codec): \(packed.count) de \(cell.count)")
        var output = [UInt8](repeating: 0, count: cell.count + 1)
        try packed.withUnsafeBytes { input in
            try output.withUnsafeMutableBytes { try TileDecompressor(codec: codec).decompress(input, into: $0, expected: cell.count) }
        }
        #expect(Array(output.prefix(cell.count)) == cell)
    }

    @Test("Random pixels do not compress with LZ4: the cell goes raw")
    func noiseGoesRaw() {
        var generator = SystemRandomNumberGenerator()
        let noise = (0..<(64 * 64 * 4)).map { _ in UInt8.random(in: 0...255, using: &generator) }
        #expect(compress(noise, .lz4).isEmpty)
    }

    @Test("A cell of one color is found and filled back")
    func solid() throws {
        let color: [UInt8] = [0x1E, 0x1E, 0x1E, 0xFF]
        let cell = Array([[UInt8]](repeating: color, count: 32 * 32).joined())
        let value = try #require(cell.withUnsafeBytes { TileBytes.solidColor($0) })
        var different = cell
        different[different.count - 2] = 0
        #expect(different.withUnsafeBytes { TileBytes.solidColor($0) } == nil)

        var output = [UInt8](repeating: 0, count: cell.count)
        withUnsafeBytes(of: value) { colorBytes in
            output.withUnsafeMutableBytes { try? TileDecompressor.fillSolid(colorBytes, into: $0, pixels: 32 * 32) }
        }
        #expect(output == cell)
    }

    @Test("Decompressing into one byte more or less than the cell is refused", arguments: TileCodec.allCases)
    func exactSize(_ codec: TileCodec) throws {
        let cell = try codeCell(64)
        let packed = compress(cell, codec)
        for expected in [cell.count - 4, cell.count + 4] {
            var output = [UInt8](repeating: 0, count: expected + 1)
            #expect(throws: TileCompressionError.self, "\(codec), \(expected)") {
                try packed.withUnsafeBytes { input in
                    try output.withUnsafeMutableBytes { try TileDecompressor(codec: codec).decompress(input, into: $0, expected: expected) }
                }
            }
        }
    }

    @Test("A destination without the extra byte is refused before decompressing")
    func destinationTooSmall() throws {
        let cell = try codeCell(64)
        let packed = compress(cell, .lz4)
        var output = [UInt8](repeating: 0, count: cell.count)
        #expect(throws: TileCompressionError.destinationTooSmall(needed: cell.count + 1, capacity: cell.count)) {
            try packed.withUnsafeBytes { input in
                try output.withUnsafeMutableBytes { try TileDecompressor(codec: .lz4).decompress(input, into: $0, expected: cell.count) }
            }
        }
    }

    @Test("The probe's TLS label names the version and the suite")
    func tlsLabel() {
        #expect(MeasurementKey.describe(version: 0x0303, cipherSuite: 0xCCAC) == "TLS 1.2 · 0xCCAC")
        #expect(MeasurementKey.describe(version: 0x0304, cipherSuite: 0x1301) == "TLS 1.3 · 0x1301")
    }
}
