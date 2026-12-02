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

    @Test("Shrunk capture (#20): a rect in the display's pixels lands on the capture's cells at 0.8, and in points at 1.6")
    func shrunkCoverage() {
        func cells(_ rect: CGRect, scale: Double, margin: Double = 0) -> [Int] {
            DamageCells.covered([rect], scale: scale, margin: margin, grid: grid).enumerated().filter(\.element).map(\.offset)
        }
        // Display pixels 160–239 are capture pixels 128–191: cell 2 of the first row.
        #expect(cells(CGRect(x: 160, y: 0, width: 80, height: 80), scale: 0.8) == [2])
        // Read as the capture's own pixels, the same rect falls on cells 2 and 3, rows 0 and 1.
        #expect(cells(CGRect(x: 160, y: 0, width: 80, height: 80), scale: 1) == [2, 3, 6, 7])
        // Display points 80–119 are capture pixels 128–191 too.
        #expect(cells(CGRect(x: 80, y: 0, width: 40, height: 40), scale: 1.6) == [2])
        // A margin of 2 pixels reaches into the neighbouring cells.
        #expect(cells(CGRect(x: 160, y: 0, width: 80, height: 80), scale: 0.8, margin: 2) == [1, 2, 3, 5, 6, 7])
        // An empty rect covers nothing, even with a margin.
        #expect(cells(.zero, scale: 0.8, margin: 2).isEmpty)
    }

    @Test("Shrunk capture (#20): the lossless candidates are both readings, a little wider; 1:1 stays as it was")
    func shrunkCandidates() {
        let rect = CGRect(x: 160, y: 0, width: 80, height: 80)
        func candidates(_ damage: FrameDamage) -> [Int] {
            damage.candidateCells(grid: grid).enumerated().filter(\.element).map(\.offset)
        }
        #expect(candidates(FrameDamage(rects: [rect])) == [2, 3, 6, 7])
        #expect(candidates(FrameDamage(rects: [rect], outputScale: 1)) == [2, 3, 6, 7])
        #expect(candidates(FrameDamage(rects: [rect], outputScale: 0.8)) == [1, 2, 3, 5, 6, 7])
        // A scale that makes no sense is read as 1:1.
        #expect(candidates(FrameDamage(rects: [rect], outputScale: .nan)) == [2, 3, 6, 7])
    }

    @Test("Shrunk capture (#20): the audit reads the rects as the display's pixels too, and finds them right")
    func shrunkAudit() throws {
        let auditor = DamageAuditor(sampleEvery: 1)
        _ = auditor.observe(CapturedFrame(buffer: try frame(), captureTime: 1, damage: FrameDamage(rects: [], outputScale: 0.8)))
        // Cell 2 changes (capture pixel 130, 10); the rect says so in the display's pixels.
        let second = try frame()
        poke(second, x: 130, y: 10)
        let damage = FrameDamage(rects: [CGRect(x: 160, y: 0, width: 80, height: 80)], scaleFactor: 2, outputScale: 0.8)
        let observed = try #require(auditor.observe(CapturedFrame(buffer: second, captureTime: 2, damage: damage)))
        #expect(observed.changedCells == 1)
        #expect(observed.missedAsDisplayPixels == 0)
        #expect(observed.extraAsDisplayPixels == 0)
        #expect(observed.cellsAsDisplayPixels == 1)
        // As the capture's pixels it covers four cells, three of them unchanged.
        #expect(observed.missedAsPixels == 0 && observed.extraAsPixels == 3)
        #expect(observed.outputScale == 0.8)

        // 1:1: no reading as the display's pixels.
        let direct = try #require(DamageAuditor().observe(CapturedFrame(buffer: try frame(), captureTime: 3, damage: FrameDamage(rects: []))))
        #expect(direct.cellsAsDisplayPixels == nil && direct.outputScale == nil)
    }

    @Test("Shrunk capture (#20): the report judges the shrunk seconds apart and names the display's mode")
    func shrunkReport() {
        var direct = DamageInterval()
        direct.frames = 60
        direct.cellsAsPixels = 100
        direct.cellsAsPoints = 400
        direct.audited = 6
        direct.changedCells = 12
        direct.missedAsPoints = 9
        direct.scaleFactor = 2
        var shrunk = DamageInterval()
        shrunk.frames = 60
        shrunk.cellsAsPixels = 300
        shrunk.cellsAsPoints = 500
        shrunk.cellsAsDisplayPixels = 200
        shrunk.audited = 6
        shrunk.changedCells = 12
        shrunk.missedAsPixels = 7
        shrunk.missedAsPoints = 11
        shrunk.missedAsDisplayPixels = 0
        shrunk.scaleFactor = 2
        shrunk.outputScale = 0.8
        var summary = SessionReportTests().summary([
            { var s = SessionReportTests().second(1); s.damage = shrunk; return s }(),
            { var s = SessionReportTests().second(2); s.damage = shrunk; return s }(),
            { var s = SessionReportTests().second(3); s.damage = direct; return s }(),
        ])
        summary.encoder = .phase1
        let report = SessionReport(summary)
        #expect(report.damage?.unit == "pixels")
        #expect(report.damage?.shrunkUnit == "pixels do monitor")
        #expect(report.damage?.shrunk?.audited == 12)
        // The summary's capture is 4096 × 2304: shrunk by 0.8, the display looked like 2560 × 1440.
        #expect(report.displayModes == [
            .init(points: PixelSize(width: 2560, height: 1440), outputScale: 0.8, seconds: 2),
            .init(points: PixelSize(width: 2048, height: 1152), outputScale: nil, seconds: 1),
        ])
        // The shrunk seconds count the display's reading: 200 cells of 64×64 BGRA, 3.3 MB.
        #expect(abs((report.damage?.rawMegabytesPerSecondMax ?? 0) - 3.2768) < 0.0001)
    }

    @Test("A second written before 0.10.0 (no reading as the display's pixels) still reads, and new ones keep it")
    func olderDamage() throws {
        var old = DamageInterval()
        old.frames = 3
        let json = String(decoding: try JSONEncoder().encode(old), as: UTF8.self)
        #expect(!json.contains("DisplayPixels") && !json.contains("outputScale"))
        #expect(try JSONDecoder().decode(DamageInterval.self, from: Data(json.utf8)) == old)
        var new = old
        new.cellsAsDisplayPixels = 5
        new.outputScale = 0.8
        let decoded = try JSONDecoder().decode(DamageInterval.self, from: JSONEncoder().encode(new))
        #expect(decoded.cellsAsDisplayPixels == 5 && decoded.outputScale == 0.8)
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
