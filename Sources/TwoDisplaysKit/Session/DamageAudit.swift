import CoreGraphics
import CoreVideo
import Foundation

/// What ScreenCaptureKit said changed in a frame (`SCStreamFrameInfo.dirtyRects`, #18). Apple does
/// not say whether the rects are in points or in pixels: the audit finds out.
public struct FrameDamage: Equatable, Sendable {
    public var rects: [CGRect]
    /// `SCStreamFrameInfo.scaleFactor`, when given.
    public var scaleFactor: Double?

    public init(rects: [CGRect], scaleFactor: Double? = nil) {
        self.rects = rects
        self.scaleFactor = scaleFactor
    }
}

/// One second of what changed on the screen, for the lossless mode's budget (#18). Counts are in
/// cells of `DamageAuditor.cell` pixels; each rect is read both as pixels and as points (×2), and
/// the audit tells which reading is right.
public struct DamageInterval: Codable, Equatable, Sendable {
    /// Frames that came with the rects (all of them in the app).
    public var frames = 0
    public var rects = 0
    /// Frames delivered with no rect at all.
    public var emptyFrames = 0
    /// Cells covered by the rects, summed over the frames: what the lossless mode would send.
    public var cellsAsPixels = 0
    public var cellsAsPoints = 0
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
        return counts.allSatisfy { (0...Self.maxCount).contains($0) } && (scaleFactor.map { $0.isFinite && $0 > 0 && $0 < 100 } ?? true)
    }
}

/// Which cells of a grid a set of rects covers.
public enum DamageCells {
    /// - Parameter scale: 1 reads the rects as pixels, 2 as points of a HiDPI display.
    public static func covered(_ rects: [CGRect], scale: Double, grid: TileGrid) -> [Bool] {
        var cells = [Bool](repeating: false, count: grid.count)
        let bounds = CGRect(x: 0, y: 0, width: grid.width, height: grid.height)
        for rect in rects {
            let scaled = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale)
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
        let asPixels = DamageCells.covered(damage.rects, scale: 1, grid: grid)
        let asPoints = DamageCells.covered(damage.rects, scale: 2, grid: grid)
        var result = DamageInterval()
        result.frames = 1
        result.rects = damage.rects.count
        result.emptyFrames = damage.rects.isEmpty ? 1 : 0
        result.cellsAsPixels = asPixels.filter { $0 }.count
        result.cellsAsPoints = asPoints.filter { $0 }.count
        result.maxCellsAsPixels = result.cellsAsPixels
        result.maxCellsAsPoints = result.cellsAsPoints
        result.scaleFactor = damage.scaleFactor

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
                    } else {
                        if asPixels[index] { result.extraAsPixels += 1 }
                        if asPoints[index] { result.extraAsPoints += 1 }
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
    }
}
