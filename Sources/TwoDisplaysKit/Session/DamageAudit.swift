import CoreGraphics
import CoreVideo
import Foundation

/// What ScreenCaptureKit said changed in a frame (`SCStreamFrameInfo.dirtyRects`, #18). Apple does
/// not say whether the rects are in points or in pixels: the audit finds out.
public struct FrameDamage: Equatable, Sendable {
    public var rects: [CGRect]
    /// `SCStreamFrameInfo.scaleFactor`, when given.
    public var scaleFactor: Double?
    /// Pixels of the capture per pixel of the display (#20): 0.8 when "looks like 2560 × 1440"
    /// (5120 px) is shrunk to the iMac's 4096; nil when the sizes match.
    public var outputScale: Double?

    public init(rects: [CGRect], scaleFactor: Double? = nil, outputScale: Double? = nil) {
        self.rects = rects
        self.scaleFactor = scaleFactor
        self.outputScale = outputScale
    }

    /// Shrinking spreads one pixel of the display over its neighbours in the capture.
    static let shrunkMargin = 2.0

    /// The scale when the capture is shrunk; nil when it is 1:1 (or the scale makes no sense).
    var shrunk: Double? {
        guard let outputScale, outputScale.isFinite, outputScale > 0, abs(outputScale - 1) > 0.001 else { return nil }
        return outputScale
    }

    /// The cells the lossless mode compares (#19): the rects read as pixels of the capture (#18).
    /// When the capture is shrunk, it is not known whether ScreenCaptureKit gives them in pixels of
    /// the capture or of the display, so both readings count, a little wider (#20). A cell too many
    /// costs a comparison on the MacBook, never bandwidth.
    public func candidateCells(grid: TileGrid) -> [Bool] {
        guard let scale = shrunk else { return DamageCells.covered(rects, scale: 1, grid: grid) }
        let asCapture = DamageCells.covered(rects, scale: 1, margin: Self.shrunkMargin, grid: grid)
        let asDisplay = DamageCells.covered(rects, scale: scale, margin: Self.shrunkMargin, grid: grid)
        return zip(asCapture, asDisplay).map { $0 || $1 }
    }
}

/// One second of what changed on the screen, for the lossless mode's budget (#18). Counts are in
/// cells of `DamageAuditor.cell` pixels; each rect is read as pixels of the capture and as points
/// of the display (×2, or ×1.6 when the capture is shrunk), and, when it is shrunk (#20), also as
/// pixels of the display (×0.8). The audit tells which reading is right.
public struct DamageInterval: Codable, Equatable, Sendable {
    /// Frames that came with the rects (all of them in the app).
    public var frames = 0
    public var rects = 0
    /// Frames delivered with no rect at all.
    public var emptyFrames = 0
    /// Cells covered by the rects, summed over the frames: what the lossless mode would send.
    public var cellsAsPixels = 0
    public var cellsAsPoints = 0
    /// The reading as pixels of the display, only with the capture shrunk (#20); nil otherwise and
    /// in the summaries written before 0.10.0.
    public var cellsAsDisplayPixels: Int?
    public var maxCellsAsDisplayPixels: Int?
    public var missedAsDisplayPixels: Int?
    public var extraAsDisplayPixels: Int?
    /// Pixels of the capture per pixel of the display (#20): 0.8 in "looks like 2560 × 1440"; nil
    /// when the capture is 1:1.
    public var outputScale: Double?
    /// The most cells covered in one frame.
    public var maxCellsAsPixels = 0
    public var maxCellsAsPoints = 0
    /// Pairs of consecutive frames compared byte for byte.
    public var audited = 0
    /// In those pairs: the cells whose bytes changed.
    public var changedCells = 0
    /// Changed, but outside the rects (the rects missed them).
    public var missedAsPixels = 0
    public var missedAsPoints = 0
    /// Inside the rects, but the bytes did not change.
    public var extraAsPixels = 0
    public var extraAsPoints = 0
    /// Pairs with no rect whose bytes changed anyway (noise on a still screen, or a missed change).
    public var changedWithoutRects = 0
    public var scaleFactor: Double?

    public init() {}

    static let maxCount = 10_000_000

    func validate() -> Bool {
        let counts = [frames, rects, emptyFrames, cellsAsPixels, cellsAsPoints, maxCellsAsPixels, maxCellsAsPoints,
                      audited, changedCells, missedAsPixels, missedAsPoints, extraAsPixels, extraAsPoints, changedWithoutRects]
            + [cellsAsDisplayPixels, maxCellsAsDisplayPixels, missedAsDisplayPixels, extraAsDisplayPixels].compactMap { $0 }
        return counts.allSatisfy { (0...Self.maxCount).contains($0) }
            && (scaleFactor.map { $0.isFinite && $0 > 0 && $0 < 100 } ?? true)
            && (outputScale.map { $0.isFinite && $0 > 0 && $0 <= 10 } ?? true)
    }
}

/// Which cells of a grid a set of rects covers.
public enum DamageCells {
    /// - Parameters:
    ///   - scale: 1 reads the rects as pixels, 2 as points of a HiDPI display; 0.8 as pixels of a
    ///     display shrunk into the capture (#20).
    ///   - margin: pixels of the grid added around each rect, after scaling.
    public static func covered(_ rects: [CGRect], scale: Double, margin: Double = 0, grid: TileGrid) -> [Bool] {
        var cells = [Bool](repeating: false, count: grid.count)
        let bounds = CGRect(x: 0, y: 0, width: grid.width, height: grid.height)
        for rect in rects where !rect.isNull && rect.width > 0 && rect.height > 0 {
            let scaled = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
                .insetBy(dx: -margin, dy: -margin)
            let clipped = scaled.intersection(bounds)
            guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { continue }
            let firstColumn = Int(clipped.minX) / grid.cell
            let lastColumn = min(grid.columns - 1, Int(clipped.maxX.rounded(.up) - 1) / grid.cell)
            let firstRow = Int(clipped.minY) / grid.cell
            let lastRow = min(grid.rows - 1, Int(clipped.maxY.rounded(.up) - 1) / grid.cell)
            guard firstColumn <= lastColumn, firstRow <= lastRow else { continue }
            for row in firstRow...lastRow {
                for column in firstColumn...lastColumn { cells[row * grid.columns + column] = true }
            }
        }
        return cells
    }
}

/// A copy of a frame's bytes, plane by plane, so the capture's buffer goes back at once.
public final class FrameCopy {
    struct Plane {
        var bytes: UnsafeMutableRawPointer
        var bytesPerRow: Int
        var rows: Int
        /// Bytes per pixel along a row (BGRA 4; 420v luma 1, chroma 1: two bytes for two pixels).
        var bytesPerPixel: Int
        /// Pixels per row of this plane, vertically (420v chroma: 2).
        var rowDivisor: Int
    }

    let width: Int
    let height: Int
    let format: OSType
    private(set) var planes: [Plane] = []

    /// nil for a format the audit does not know (only BGRA and 420v/420f).
    public init?(_ buffer: CVPixelBuffer) {
        width = CVPixelBufferGetWidth(buffer)
        height = CVPixelBufferGetHeight(buffer)
        format = CVPixelBufferGetPixelFormatType(buffer)
        guard let layout = Self.layout(format) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        for (index, plane) in layout.enumerated() {
            let base = layout.count > 1 ? CVPixelBufferGetBaseAddressOfPlane(buffer, index) : CVPixelBufferGetBaseAddress(buffer)
            let bytesPerRow = layout.count > 1 ? CVPixelBufferGetBytesPerRowOfPlane(buffer, index) : CVPixelBufferGetBytesPerRow(buffer)
            let rows = layout.count > 1 ? CVPixelBufferGetHeightOfPlane(buffer, index) : height
            guard let base else {
                planes.forEach { $0.bytes.deallocate() }
                return nil
            }
            let copy = UnsafeMutableRawPointer.allocate(byteCount: bytesPerRow * rows, alignment: 64)
            memcpy(copy, base, bytesPerRow * rows)
            planes.append(Plane(bytes: copy, bytesPerRow: bytesPerRow, rows: rows, bytesPerPixel: plane.bytesPerPixel, rowDivisor: plane.rowDivisor))
        }
    }

    deinit {
        planes.forEach { $0.bytes.deallocate() }
    }

    static func layout(_ format: OSType) -> [(bytesPerPixel: Int, rowDivisor: Int)]? {
        switch format {
        case kCVPixelFormatType_32BGRA: [(4, 1)]
        case kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange: [(1, 1), (1, 2)]
        default: nil
        }
    }

    /// The cells whose bytes differ between this copy and `buffer` (same size and format), or nil.
    /// The buffer is read in place, without a copy.
    public func changedCells(comparedWith buffer: CVPixelBuffer, grid: TileGrid) -> [Bool]? {
        guard CVPixelBufferGetWidth(buffer) == width, CVPixelBufferGetHeight(buffer) == height,
              CVPixelBufferGetPixelFormatType(buffer) == format, grid.width == width, grid.height == height,
              let layout = Self.layout(format)
        else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        var theirs: [Plane] = []
        for (index, plane) in layout.enumerated() {
            let base = layout.count > 1 ? CVPixelBufferGetBaseAddressOfPlane(buffer, index) : CVPixelBufferGetBaseAddress(buffer)
            let bytesPerRow = layout.count > 1 ? CVPixelBufferGetBytesPerRowOfPlane(buffer, index) : CVPixelBufferGetBytesPerRow(buffer)
            let rows = layout.count > 1 ? CVPixelBufferGetHeightOfPlane(buffer, index) : height
            guard let base, rows == planes[index].rows else { return nil }
            theirs.append(Plane(bytes: base, bytesPerRow: bytesPerRow, rows: rows, bytesPerPixel: plane.bytesPerPixel, rowDivisor: plane.rowDivisor))
        }
        var changed = [Bool](repeating: false, count: grid.count)
        for index in 0..<grid.count {
            let rect = grid.rect(index)
            planes: for (mine, other) in zip(planes, theirs) {
                let rowBytes = rect.width * mine.bytesPerPixel
                let firstRow = rect.y / mine.rowDivisor
                let lastRow = min(mine.rows, (rect.y + rect.height + mine.rowDivisor - 1) / mine.rowDivisor)
                let offset = rect.x * mine.bytesPerPixel
                for row in firstRow..<lastRow where memcmp(mine.bytes + row * mine.bytesPerRow + offset, other.bytes + row * other.bytesPerRow + offset, rowBytes) != 0 {
                    changed[index] = true
                    break planes
                }
            }
        }
        return changed
    }
}

/// Watches the rects of each captured frame and, every `sampleEvery` frames, compares a pair of
/// consecutive frames byte for byte to check them (#18). Only numbers come out: no pixel is kept
/// past the next frame, and nothing is written anywhere.
///
/// Called on the capture's queue, one frame at a time.
public final class DamageAuditor: @unchecked Sendable {
    public static let cell = 64
    public let sampleEvery: Int

    private var frameIndex = 0
    private var pending: FrameCopy?

    public init(sampleEvery: Int = 10) {
        self.sampleEvery = max(1, sampleEvery)
    }

    /// What one frame adds to the second's numbers; nil when the frame came without rects.
    public func observe(_ frame: CapturedFrame) -> DamageInterval? {
        guard let damage = frame.damage else { return nil }
        let grid = TileGrid(width: CVPixelBufferGetWidth(frame.buffer), height: CVPixelBufferGetHeight(frame.buffer), cell: Self.cell)
        // Shrunk (#20): pixels of the display are 0.8 of the capture's, and its points 1.6.
        let shrunk = damage.shrunk
        let asPixels = DamageCells.covered(damage.rects, scale: 1, grid: grid)
        let asPoints = DamageCells.covered(damage.rects, scale: 2 * (shrunk ?? 1), grid: grid)
        let asDisplayPixels = shrunk.map { DamageCells.covered(damage.rects, scale: $0, grid: grid) }
        var result = DamageInterval()
        result.frames = 1
        result.rects = damage.rects.count
        result.emptyFrames = damage.rects.isEmpty ? 1 : 0
        result.cellsAsPixels = asPixels.filter { $0 }.count
        result.cellsAsPoints = asPoints.filter { $0 }.count
        result.maxCellsAsPixels = result.cellsAsPixels
        result.maxCellsAsPoints = result.cellsAsPoints
        result.scaleFactor = damage.scaleFactor
        if let asDisplayPixels {
            result.cellsAsDisplayPixels = asDisplayPixels.filter { $0 }.count
            result.maxCellsAsDisplayPixels = result.cellsAsDisplayPixels
            result.missedAsDisplayPixels = 0
            result.extraAsDisplayPixels = 0
            result.outputScale = shrunk
        }

        // The frame before was copied: compare, then forget it.
        if let previous = pending {
            pending = nil
            if let changed = previous.changedCells(comparedWith: frame.buffer, grid: grid) {
                result.audited = 1
                for index in 0..<grid.count {
                    if changed[index] {
                        result.changedCells += 1
                        if !asPixels[index] { result.missedAsPixels += 1 }
                        if !asPoints[index] { result.missedAsPoints += 1 }
                        if asDisplayPixels?[index] == false { result.missedAsDisplayPixels? += 1 }
                    } else {
                        if asPixels[index] { result.extraAsPixels += 1 }
                        if asPoints[index] { result.extraAsPoints += 1 }
                        if asDisplayPixels?[index] == true { result.extraAsDisplayPixels? += 1 }
                    }
                }
                if damage.rects.isEmpty, result.changedCells > 0 { result.changedWithoutRects = 1 }
            }
        }
        frameIndex += 1
        if frameIndex % sampleEvery == 0 { pending = FrameCopy(frame.buffer) }
        return result
    }
}

extension DamageInterval {
    /// Adds one frame's numbers (or another interval) to this one.
    public mutating func add(_ other: DamageInterval) {
        frames += other.frames
        rects += other.rects
        emptyFrames += other.emptyFrames
        cellsAsPixels += other.cellsAsPixels
        cellsAsPoints += other.cellsAsPoints
        maxCellsAsPixels = max(maxCellsAsPixels, other.maxCellsAsPixels)
        maxCellsAsPoints = max(maxCellsAsPoints, other.maxCellsAsPoints)
        audited += other.audited
        changedCells += other.changedCells
        missedAsPixels += other.missedAsPixels
        missedAsPoints += other.missedAsPoints
        extraAsPixels += other.extraAsPixels
        extraAsPoints += other.extraAsPoints
        changedWithoutRects += other.changedWithoutRects
        if other.scaleFactor != nil { scaleFactor = other.scaleFactor }
        func sum(_ a: Int?, _ b: Int?) -> Int? { a == nil && b == nil ? nil : (a ?? 0) + (b ?? 0) }
        cellsAsDisplayPixels = sum(cellsAsDisplayPixels, other.cellsAsDisplayPixels)
        maxCellsAsDisplayPixels = [maxCellsAsDisplayPixels, other.maxCellsAsDisplayPixels].compactMap { $0 }.max()
        missedAsDisplayPixels = sum(missedAsDisplayPixels, other.missedAsDisplayPixels)
        extraAsDisplayPixels = sum(extraAsDisplayPixels, other.extraAsDisplayPixels)
        if other.outputScale != nil { outputScale = other.outputScale }
    }
}
