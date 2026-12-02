import CoreVideo
import Foundation

/// The sender's side of the lossless mode (#19): a copy of exactly what the receiver has
/// ("sent"), and the pieces that bring it up to the newest frame.
///
/// ScreenCaptureKit's rects say where to look, but they are not trusted alone (#18: in a real
/// session they missed 125 cells in 3,558 pairs and covered 4.8× more than changed). Each
/// candidate cell is compared with the copy, and a slice of the screen is swept with every
/// update, so a missed cell is caught within `sweepFrames` updates. Changed cells next to each
/// other in a row go as one piece.
///
/// Used on one serial queue.
public final class LosslessEncoder: @unchecked Sendable {
    /// The size the sender aims at for one message.
    public static let targetMessageBytes = 2 * 1024 * 1024
    /// At most this many cells in one piece: pieces compress in parallel.
    public static let maxRunCells = 16
    /// A full sweep takes this many updates (0.6 s at 60 per second).
    public static let sweepFrames = 36

    public let grid: TileGrid
    private let stride: Int
    private let sent: UnsafeMutableRawPointer
    private var known: [Bool]
    private var candidates: [Bool]
    private var sweepCursor = 0
    private let workers: Int
    private let compressors: [TileCompressor]

    public init(width: Int, height: Int, cell: Int) {
        grid = TileGrid(width: width, height: height, cell: cell)
        stride = width * 4
        sent = UnsafeMutableRawPointer.allocate(byteCount: stride * height, alignment: 64)
        memset(sent, 0, stride * height)
        known = [Bool](repeating: false, count: grid.count)
        candidates = [Bool](repeating: false, count: grid.count)
        workers = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))
        compressors = (0..<workers).map { _ in TileCompressor(codec: .lz4) }
    }

    deinit {
        sent.deallocate()
    }

    /// A frame's rects (in pixels, #18; both readings when the capture is shrunk, #20) become
    /// candidates; a frame without them makes every cell one.
    public func note(_ damage: FrameDamage?) {
        guard let damage else { return markAllCandidates() }
        for (index, covered) in damage.candidateCells(grid: grid).enumerated() where covered {
            candidates[index] = true
        }
    }

    /// Every cell is compared at the next update (the screen went still, or after a refresh).
    public func markAllCandidates() {
        for index in candidates.indices { candidates[index] = true }
    }

    /// The receiver lost what it had (it asked for a refresh): everything goes again.
    public func invalidate() {
        for index in known.indices { known[index] = false }
    }

    /// Whether the receiver has every cell (a first full screen went out).
    public var isComplete: Bool { !known.contains(false) }

    /// Compares the candidate cells of `frame` (BGRA, the grid's size), the cells the receiver does
    /// not have and the next slice of the sweep with the copy; copies the changed ones into it.
    /// - Returns: the pieces, grouped in messages of about `targetMessageBytes`, and how many cells
    ///   changed. Nothing when nothing changed.
    public func update(from frame: CVPixelBuffer, sweep: Bool = true) -> (messages: [[TileUpdate.Tile]], changedCells: Int) {
        guard CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetWidth(frame) == grid.width, CVPixelBufferGetHeight(frame) == grid.height
        else { return ([], 0) }
        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(frame) else { return ([], 0) }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(frame)

        if sweep {
            let slice = max(1, (grid.count + Self.sweepFrames - 1) / Self.sweepFrames)
            for offset in 0..<slice { candidates[(sweepCursor + offset) % grid.count] = true }
            sweepCursor = (sweepCursor + slice) % grid.count
        }

        var changed = [Bool](repeating: false, count: grid.count)
        var changedCount = 0
        for index in 0..<grid.count where candidates[index] || !known[index] {
            let rect = grid.rect(index)
            let rowBytes = rect.width * 4
            var differs = !known[index]
            if !differs {
                for row in 0..<rect.height {
                    let offset = (rect.y + row) * bytesPerRow + rect.x * 4
                    if memcmp(base + offset, sent + (rect.y + row) * stride + rect.x * 4, rowBytes) != 0 {
                        differs = true
                        break
                    }
                }
            }
            if differs {
                for row in 0..<rect.height {
                    memcpy(sent + (rect.y + row) * stride + rect.x * 4, base + (rect.y + row) * bytesPerRow + rect.x * 4, rowBytes)
                }
                known[index] = true
                changed[index] = true
                changedCount += 1
            }
        }
        for index in candidates.indices { candidates[index] = false }
        guard changedCount > 0 else { return ([], 0) }

        let pieces = compress(runs(changed))
        return (Self.group(pieces), changedCount)
    }

    /// The hash of each cell of what the receiver must have now.
    public func hashes() -> [UInt64] {
        CellHash.hashes(sent, bytesPerRow: stride, grid: grid)
    }

    /// The copy's bytes of `rect` (for the tests).
    public func sentBytes(_ rect: TileRect) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: rect.width * rect.height * 4)
        bytes.withUnsafeMutableBytes { TileBytes.extract(rect, from: sent, bytesPerRow: stride, into: $0.baseAddress!) }
        return bytes
    }

    // MARK: - Pieces

    /// Changed cells next to each other in a row, up to `maxRunCells`, as rectangles.
    func runs(_ changed: [Bool]) -> [TileRect] {
        var rects: [TileRect] = []
        for row in 0..<grid.rows {
            var column = 0
            while column < grid.columns {
                guard changed[row * grid.columns + column] else {
                    column += 1
                    continue
                }
                let first = grid.rect(row * grid.columns + column)
                var width = first.width
                var count = 1
                while column + count < grid.columns, count < Self.maxRunCells, changed[row * grid.columns + column + count] {
                    width += grid.rect(row * grid.columns + column + count).width
                    count += 1
                }
                rects.append(TileRect(x: first.x, y: first.y, width: width, height: first.height))
                column += count
            }
        }
        return rects
    }

    /// Each piece of the copy: one color, LZ4, or raw when it does not compress; in parallel.
    func compress(_ rects: [TileRect]) -> [TileUpdate.Tile] {
        let buffer = UnsafeMutableBufferPointer<TileUpdate.Tile?>.allocate(capacity: rects.count)
        buffer.initialize(repeating: nil)
        defer {
            buffer.deinitialize()
            buffer.deallocate()
        }
        let maxBytes = Self.maxRunCells * grid.cell * grid.cell * 4
        // Each worker writes its own slots and uses its own compressor.
        let results = Shared(buffer), source = Shared(UnsafeRawPointer(sent)), stride = self.stride
        let workers = min(self.workers, rects.count), compressors = Shared(self.compressors)
        DispatchQueue.concurrentPerform(iterations: workers) { worker in
            let results = results.value, sent = source.value, compressors = compressors.value
            let scratch = UnsafeMutableRawPointer.allocate(byteCount: maxBytes, alignment: 64)
            defer { scratch.deallocate() }
            var index = worker
            while index < rects.count {
                let rect = rects[index]
                let rawCount = rect.width * rect.height * 4
                TileBytes.extract(rect, from: sent, bytesPerRow: stride, into: scratch)
                let source = UnsafeRawBufferPointer(start: scratch, count: rawCount)
                if let color = TileBytes.solidColor(source) {
                    results[index] = TileUpdate.Tile(rect: rect, encoding: .solid, bytes: withUnsafeBytes(of: color) { Data($0) })
                } else {
                    var output = Data(count: rawCount)
                    let written = output.withUnsafeMutableBytes { compressors[worker].compress(source, into: $0) }
                    if written > 0 {
                        output.count = written
                        results[index] = TileUpdate.Tile(rect: rect, encoding: .lz4, bytes: output)
                    } else {
                        results[index] = TileUpdate.Tile(rect: rect, encoding: .raw, bytes: Data(source))
                    }
                }
                index += workers
            }
        }
        return buffer.compactMap { $0 }
    }

    /// Pieces in messages of about `targetMessageBytes` (a piece is never split).
    static func group(_ pieces: [TileUpdate.Tile]) -> [[TileUpdate.Tile]] {
        var messages: [[TileUpdate.Tile]] = []
        var current: [TileUpdate.Tile] = []
        var size = TileUpdate.headerSize
        for piece in pieces {
            let pieceSize = TileUpdate.tileHeaderSize + piece.bytes.count
            if !current.isEmpty, size + pieceSize > targetMessageBytes || current.count == TileUpdate.maxTiles {
                messages.append(current)
                current = []
                size = TileUpdate.headerSize
            }
            current.append(piece)
            size += pieceSize
        }
        if !current.isEmpty { messages.append(current) }
        return messages
    }
}

/// One lossless message, decompressed: each piece's BGRA rows, packed, ready for the screen.
public struct DecodedTiles: @unchecked Sendable {
    public var sequence: UInt32
    public var captureTime: UInt64
    public var isLast: Bool
    public var rects: [TileRect]
    /// Where each piece's rows start in `pixels` (each piece has room to spare after it).
    public var offsets: [Int]
    public var pixels: Data
    public var decodedAt: UInt64
    public var decodeMilliseconds: Double
}

/// The receiver's side: checks nothing about the offer (the session does, before), only that
/// every piece comes back to exactly its size; decompresses in parallel.
public final class LosslessDecoder: @unchecked Sendable {
    /// Room after each piece: the decoder may write one byte past it (#18).
    static let slack = 64
    private let workers = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))

    public init() {}

    public func decode(_ update: TileUpdate) throws -> DecodedTiles {
        let started = MonotonicClock.now()
        var offsets: [Int] = []
        var total = 0
        for tile in update.tiles {
            offsets.append(total)
            total += tile.rawCount + Self.slack
        }
        var pixels = Data(count: total)
        let failure = DecodeFailure()
        let tiles = update.tiles, workers = min(self.workers, tiles.count), starts = offsets
        pixels.withUnsafeMutableBytes { output in
            // Each worker writes only its own pieces' slots.
            let shared = Shared(output.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                let base = shared.value
                var decompressors: [TileCodec: TileDecompressor] = [:]
                var index = worker
                while index < tiles.count {
                    let tile = tiles[index]
                    let destination = UnsafeMutableRawBufferPointer(start: base + starts[index], count: tile.rawCount + 1)
                    do {
                        try tile.bytes.withUnsafeBytes { source in
                            switch tile.encoding {
                            case .raw:
                                memcpy(destination.baseAddress!, source.baseAddress!, tile.rawCount)
                            case .solid:
                                try TileDecompressor.fillSolid(source, into: destination, pixels: tile.rect.width * tile.rect.height)
                            case .lz4, .lzfse:
                                let codec = tile.encoding.codec!
                                let decompressor = decompressors[codec] ?? TileDecompressor(codec: codec)
                                decompressors[codec] = decompressor
                                try decompressor.decompress(source, into: destination, expected: tile.rawCount)
                            }
                        }
                    } catch {
                        failure.set(error)
                    }
                    index += workers
                }
            }
        }
        if let error = failure.error { throw error }
        let decodedAt = MonotonicClock.now()
        return DecodedTiles(
            sequence: update.sequence, captureTime: update.captureTime, isLast: update.isLast,
            rects: update.tiles.map(\.rect), offsets: offsets, pixels: pixels,
            decodedAt: decodedAt, decodeMilliseconds: MonotonicClock.milliseconds(from: started, to: decodedAt)
        )
    }
}

/// A value handed to the parallel workers, each of which touches only its own part of it.
private struct Shared<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

private final class DecodeFailure: @unchecked Sendable {
    private let lock = NSLock()
    private var first: Error?
    func set(_ error: Error) { lock.withLock { if first == nil { first = error } } }
    var error: Error? { lock.withLock { first } }
}

/// The receiver's picture kept on the CPU: for the tests and the probe, which have no screen.
/// The app keeps the same picture on the GPU (`LosslessCanvas`).
public final class TileCanvas: @unchecked Sendable {
    public let width: Int
    public let height: Int
    private let lock = NSLock()
    private var bytes: [UInt8]

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
        bytes = [UInt8](repeating: 0, count: width * height * 4)
    }

    public func apply(_ tiles: DecodedTiles) {
        lock.withLock {
            bytes.withUnsafeMutableBytes { canvas in
                tiles.pixels.withUnsafeBytes { pixels in
                    for (rect, offset) in zip(tiles.rects, tiles.offsets) {
                        let rowBytes = rect.width * 4
                        for row in 0..<rect.height {
                            memcpy(canvas.baseAddress! + (rect.y + row) * width * 4 + rect.x * 4, pixels.baseAddress! + offset + row * rowBytes, rowBytes)
                        }
                    }
                }
            }
        }
    }

    public func verify(_ request: VerifyRequest) -> VerifyResult {
        let grid = TileGrid(width: width, height: height, cell: request.cell)
        let mine = lock.withLock { bytes.withUnsafeBytes { CellHash.hashes($0.baseAddress!, bytesPerRow: width * 4, grid: grid) } }
        return VerifyResult.compare(mine, request)
    }

    /// Whether the picture is exactly `buffer` (BGRA, same size).
    public func matches(_ buffer: CVPixelBuffer) -> Bool {
        guard CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height else { return false }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return false }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        return lock.withLock {
            bytes.withUnsafeBytes { canvas in
                (0..<height).allSatisfy { row in memcmp(canvas.baseAddress! + row * width * 4, base + row * stride, width * 4) == 0 }
            }
        }
    }
}

extension VerifyResult {
    /// The receiver's hashes against the sender's.
    public static func compare(_ mine: [UInt64], _ request: VerifyRequest) -> VerifyResult {
        guard mine.count == request.hashes.count else {
            return VerifyResult(sequence: request.sequence, cells: max(mine.count, request.hashes.count), mismatched: max(mine.count, request.hashes.count), firstMismatch: 0)
        }
        let differing = zip(mine, request.hashes).enumerated().filter { $0.element.0 != $0.element.1 }.map(\.offset)
        return VerifyResult(sequence: request.sequence, cells: mine.count, mismatched: differing.count, firstMismatch: differing.first ?? -1)
    }
}
