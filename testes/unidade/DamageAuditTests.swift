import CoreVideo
import Foundation
import Testing
@testable import TwoDisplaysKit
import TestSupport

@Suite("What changed on the screen, and the audit of the rects (#18)")
struct DamageAuditTests {
    let grid = TileGrid(width: 256, height: 128, cell: 64)

    @Test("A rect covers the cells it touches, read as pixels or as points (×2), clipped to the frame")
    func coverage() {
        func cells(_ rects: [CGRect], scale: Double) -> [Int] {
            DamageCells.covered(rects, scale: scale, grid: grid).enumerated().filter(\.element).map(\.offset)
        }
        #expect(cells([CGRect(x: 0, y: 0, width: 64, height: 64)], scale: 1) == [0])
        #expect(cells([CGRect(x: 60, y: 0, width: 10, height: 10)], scale: 1) == [0, 1])
        #expect(cells([CGRect(x: 32, y: 32, width: 32, height: 32)], scale: 2) == [5])
        // From (200, 100) to the frame's corner: the last column of the second row only.
        #expect(cells([CGRect(x: 200, y: 100, width: 500, height: 500)], scale: 1) == [7])
        #expect(cells([CGRect(x: 200, y: 30, width: 500, height: 500)], scale: 1) == [3, 7])
        #expect(cells([CGRect(x: 1000, y: 1000, width: 10, height: 10), .zero], scale: 1).isEmpty)
    }

    /// A BGRA or 420v frame of the grid's size, filled with `value`.
    func frame(_ format: OSType = kCVPixelFormatType_32BGRA, value: UInt8 = 0x40) throws -> CVPixelBuffer {
        let buffer = try #require(PixelBuffers.makeBuffer(width: grid.width, height: grid.height, format: format))
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let planes = max(1, CVPixelBufferGetPlaneCount(buffer))
        for plane in 0..<planes {
            let base = CVPixelBufferGetPlaneCount(buffer) > 0 ? CVPixelBufferGetBaseAddressOfPlane(buffer, plane)! : CVPixelBufferGetBaseAddress(buffer)!
            let bytes = CVPixelBufferGetPlaneCount(buffer) > 0
                ? CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) * CVPixelBufferGetHeightOfPlane(buffer, plane)
                : CVPixelBufferGetDataSize(buffer)
            memset(base, Int32(value), bytes)
        }
        return buffer
    }

    /// Changes one byte at pixel (x, y) of `plane` (BGRA: the blue byte; 420v chroma: the Cb of that pixel's pair).
    func poke(_ buffer: CVPixelBuffer, x: Int, y: Int, plane: Int = 0) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        if CVPixelBufferGetPlaneCount(buffer) > 0 {
            let base = CVPixelBufferGetBaseAddressOfPlane(buffer, plane)!.assumingMemoryBound(to: UInt8.self)
            let row = plane == 0 ? y : y / 2
            let column = plane == 0 ? x : x / 2 * 2
            base[row * CVPixelBufferGetBytesPerRowOfPlane(buffer, plane) + column] &+= 1
        } else {
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            base[y * CVPixelBufferGetBytesPerRow(buffer) + x * 4] &+= 1
        }
    }

    @Test("The byte comparison finds the one changed cell, in BGRA and in 420v (luma and chroma)")
    func comparison() throws {
        for (format, plane) in [(kCVPixelFormatType_32BGRA, 0), (kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 0), (kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, 1)] {
            let before = try #require(FrameCopy(try frame(format)))
            let after = try frame(format)
            #expect(before.changedCells(comparedWith: after, grid: grid)?.contains(true) == false, "\(format) igual")
            poke(after, x: 130, y: 70, plane: plane)
            let changed = try #require(before.changedCells(comparedWith: after, grid: grid))
            #expect(changed.enumerated().filter(\.element).map(\.offset) == [6], "\(format), plano \(plane)")
        }
    }

    @Test("Another size or format is not compared")
    func mismatch() throws {
        let before = try #require(FrameCopy(try frame()))
        #expect(before.changedCells(comparedWith: try frame(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), grid: grid) == nil)
    }

    @Test("The audit: right rects miss nothing as pixels, the points reading misses, and a lying frame is caught")
    func audit() throws {
        let auditor = DamageAuditor(sampleEvery: 1)
        let first = try frame()
        _ = auditor.observe(CapturedFrame(buffer: first, captureTime: 1, damage: FrameDamage(rects: [CGRect(x: 0, y: 0, width: 256, height: 128)], scaleFactor: 2)))

        // Cell 6 (x 128–191, y 64–127) changes, and the rect says so in pixels.
        let second = try frame()
        poke(second, x: 130, y: 70)
        let right = try #require(auditor.observe(CapturedFrame(buffer: second, captureTime: 2, damage: FrameDamage(rects: [CGRect(x: 128, y: 64, width: 64, height: 64)]))))
        #expect(right.audited == 1 && right.changedCells == 1)
        #expect(right.missedAsPixels == 0)
        #expect(right.missedAsPoints == 1)
        #expect(right.cellsAsPixels == 1)

        // The next frame changes cell 0 but says nothing.
        let third = try frame()
        poke(third, x: 130, y: 70)
        poke(third, x: 1, y: 1)
        let lying = try #require(auditor.observe(CapturedFrame(buffer: third, captureTime: 3, damage: FrameDamage(rects: []))))
        #expect(lying.emptyFrames == 1)
        #expect(lying.changedWithoutRects == 1)
        #expect(lying.missedAsPixels == 1)
    }

    @Test("Without rects (synthetic frames), nothing is counted")
    func noRects() throws {
        #expect(DamageAuditor().observe(CapturedFrame(buffer: try frame(), captureTime: 1)) == nil)
    }

    @Test("Only one frame in `sampleEvery` is copied: the others are not compared")
    func sampling() throws {
        let auditor = DamageAuditor(sampleEvery: 3)
        var audited = 0
        for time in 1...9 {
            let observed = auditor.observe(CapturedFrame(buffer: try frame(), captureTime: UInt64(time), damage: FrameDamage(rects: [])))
            audited += observed?.audited ?? 0
        }
        // Copies at frames 3, 6 and 9; compared at 4 and 7.
        #expect(audited == 2)
    }

    @Test("The report reads the unit from the audit and turns cells into raw lossless MB/s")
    func report() {
        var second = DamageInterval()
        second.frames = 60
        second.cellsAsPixels = 100
        second.cellsAsPoints = 400
        second.audited = 6
        second.changedCells = 12
        second.missedAsPixels = 0
        second.missedAsPoints = 9
        var summary = SessionReportTests().summary([
            SessionReportTests().second(1),
            { var s = SessionReportTests().second(2); s.damage = second; return s }(),
        ])
        var report = SessionReport(summary)
        let damage = report.damage
        #expect(damage?.unit == "pixels")
        #expect(damage?.total.audited == 6)
        // 100 cells of 64×64 BGRA in one second: 1.6 MB.
        #expect(abs((damage?.rawMegabytesPerSecondMax ?? 0) - 1.6384) < 0.0001)

        summary.intervals = [SessionReportTests().second(1)]
        report = SessionReport(summary)
        #expect(report.damage == nil)
    }

    @Test("The recorder adds each frame's numbers into the second, and the next second starts empty")
    func recorder() {
        let recorder = SessionRecorder(summary: SessionReportTests().summary(nil))
        var frame = DamageInterval()
        frame.frames = 1
        frame.cellsAsPixels = 10
        frame.maxCellsAsPixels = 10
        recorder.damaged(frame)
        frame.cellsAsPixels = 30
        frame.maxCellsAsPixels = 30
        recorder.damaged(frame)
        let first = recorder.snapshot(queuedBytes: 0, clock: nil)
        #expect(first.damage?.frames == 2)
        #expect(first.damage?.cellsAsPixels == 40)
        #expect(first.damage?.maxCellsAsPixels == 30)
        #expect(recorder.snapshot(queuedBytes: 0, clock: nil).damage == nil)
    }

    @Test("A summary written before 0.8.0 (no damage) still reads")
    func oldSummaries() throws {
        let old = OverlaySamples.snapshot()
        let decoded = try JSONDecoder().decode(SessionSnapshot.self, from: JSONEncoder().encode(old))
        #expect(decoded.damage == nil)
        #expect(!String(decoding: try JSONEncoder().encode(old), as: UTF8.self).contains("damage"))
    }
}
