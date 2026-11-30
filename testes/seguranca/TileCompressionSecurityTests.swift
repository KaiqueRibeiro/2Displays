import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// In #19 the cells come from the network: whatever the bytes, decompressing never writes past
/// the cell and never yields a size other than the cell's.
@Suite("Lossless cells refuse bad bytes (#18)")
struct TileCompressionSecurityTests {
    @Test("Random bytes never crash the decompressors and never pass as a cell (fixed seed)", arguments: TileCodec.allCases)
    func fuzz(_ codec: TileCodec) {
        var random = SeededGenerator(seed: 0x18_1055)
        let expected = 64 * 64 * 4
        // A guard after the extra byte: it must stay untouched.
        var output = [UInt8](repeating: 0, count: expected + 1 + 16)
        var accepted = 0
        let decompressor = TileDecompressor(codec: codec)
        for _ in 0..<2_000 {
            let count = Int.random(in: 1...4_096, using: &random)
            let bytes = (0..<count).map { _ in UInt8.random(in: 0...255, using: &random) }
            for index in (expected + 1)..<output.count { output[index] = 0xA5 }
            let ok = bytes.withUnsafeBytes { input in
                output.withUnsafeMutableBytes { all in
                    let destination = UnsafeMutableRawBufferPointer(rebasing: all[0..<(expected + 1)])
                    return (try? decompressor.decompress(input, into: destination, expected: expected)) != nil
                }
            }
            if ok { accepted += 1 }
            #expect(output[(expected + 1)...].allSatisfy { $0 == 0xA5 }, "escreveu além do pedaço")
        }
        // Random bytes are never a whole cell (with this seed; even if one were, it would have the
        // cell's size and stay inside it).
        #expect(accepted == 0)
    }

    @Test("A cell of one color needs exactly 4 bytes and room for every pixel")
    func solidLimits() {
        var output = [UInt8](repeating: 0, count: 16)
        #expect(throws: TileCompressionError.self) {
            try [UInt8](repeating: 1, count: 5).withUnsafeBytes { color in
                try output.withUnsafeMutableBytes { try TileDecompressor.fillSolid(color, into: $0, pixels: 4) }
            }
        }
        #expect(throws: TileCompressionError.self) {
            try [UInt8](repeating: 1, count: 4).withUnsafeBytes { color in
                try output.withUnsafeMutableBytes { try TileDecompressor.fillSolid(color, into: $0, pixels: 5) }
            }
        }
    }
}
