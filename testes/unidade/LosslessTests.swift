import CoreVideo
import Foundation
import SyntheticFrames
import Testing
@testable import TwoDisplaysKit
import TwoDisplaysSenderCore
import TestSupport

/// Fictitious BGRA frames for the lossless tests: code text, and one pixel changed on demand.
enum LosslessFrames {
    static func code(_ width: Int = 256, _ height: Int = 128, frame: Int = 0, scroll: Int = 0) -> CVPixelBuffer {
        let buffer = PixelBuffers.makeBuffer(width: width, height: height)!
        SyntheticFrameSource(width: width, height: height, scrollFrames: scroll).write(frame: frame, into: buffer)
        return buffer
    }

    /// A copy of `buffer` with the pixel at (x, y) changed.
    static func poked(_ buffer: CVPixelBuffer, x: Int, y: Int) -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let copy = PixelBuffers.makeBuffer(width: width, height: height)!
        PixelBuffers.copy(TileRect(x: 0, y: 0, width: width, height: height), from: buffer, into: copy)
        CVPixelBufferLockBaseAddress(copy, [])
        let base = CVPixelBufferGetBaseAddress(copy)!.assumingMemoryBound(to: UInt8.self)
        base[y * CVPixelBufferGetBytesPerRow(copy) + x * 4] &+= 1
        CVPixelBufferUnlockBaseAddress(copy, [])
        return copy
    }

    /// The encoder's messages, through the wire and the decoder, onto a canvas.
    static func apply(_ messages: [[TileUpdate.Tile]], to canvas: TileCanvas, sequence: inout UInt32) throws {
        let decoder = LosslessDecoder()
        for (index, tiles) in messages.enumerated() {
            let update = TileUpdate(sequence: sequence, captureTime: 1, flags: index == messages.count - 1 ? .last : [], tiles: tiles)
            sequence += 1
            guard case .tileUpdate(let received) = try Message(frame: try Frame.decode(try Message.tileUpdate(update).encoded())) else {
                throw ProtocolError.truncated
            }
            canvas.apply(try decoder.decode(received))
        }
    }
}

@Suite("Lossless mode: the sender's copy and its pieces (#19)")
struct LosslessEncoderTests {
    @Test("The first update sends every cell; the same frame again sends nothing")
    func firstAndSame() {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        let frame = LosslessFrames.code()
        let first = encoder.update(from: frame)
        #expect(first.changedCells == 8)
        #expect(encoder.isComplete)
        #expect(!first.messages.isEmpty)
        encoder.markAllCandidates()
        #expect(encoder.update(from: frame).changedCells == 0)
    }

    @Test("A changed pixel inside the rects: only its cell goes, and the copy follows")
    func oneCell() {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        let frame = LosslessFrames.code()
        _ = encoder.update(from: frame)
        let changed = LosslessFrames.poked(frame, x: 130, y: 70)
        encoder.note(FrameDamage(rects: [CGRect(x: 128, y: 64, width: 64, height: 64)]))
        let update = encoder.update(from: changed, sweep: false)
        #expect(update.changedCells == 1)
        #expect(update.messages.flatMap { $0 }.map(\.rect) == [TileRect(x: 128, y: 64, width: 64, height: 64)])
    }

    @Test("Shrunk capture (#20): a rect in the display's pixels brings its cell without the sweep; read only as the capture's pixels, it would miss")
    func shrunkRect() {
        let frame = LosslessFrames.code(512, 128)
        // Capture pixel (400, 10) is cell 6 (x 384–447); in the display's pixels (÷ 0.8), x 480–559.
        let changed = LosslessFrames.poked(frame, x: 400, y: 10)
        let rect = CGRect(x: 480, y: 0, width: 80, height: 80)

        let shrunk = LosslessEncoder(width: 512, height: 128, cell: 64)
        _ = shrunk.update(from: frame)
        shrunk.note(FrameDamage(rects: [rect], scaleFactor: 2, outputScale: 0.8))
        let update = shrunk.update(from: changed, sweep: false)
        #expect(update.changedCells == 1)
        #expect(update.messages.flatMap { $0 }.map(\.rect) == [TileRect(x: 384, y: 0, width: 64, height: 64)])

        let direct = LosslessEncoder(width: 512, height: 128, cell: 64)
        _ = direct.update(from: frame)
        direct.note(FrameDamage(rects: [rect], scaleFactor: 2))
        #expect(direct.update(from: changed, sweep: false).changedCells == 0)
    }

    @Test("A change the rects missed is found by the sweep within a full turn")
    func sweepFindsMissed() {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        let frame = LosslessFrames.code()
        _ = encoder.update(from: frame)
        let changed = LosslessFrames.poked(frame, x: 1, y: 100)
        var found = 0
        for _ in 0..<LosslessEncoder.sweepFrames {
            encoder.note(FrameDamage(rects: []))
            found += encoder.update(from: changed).changedCells
        }
        #expect(found == 1)
    }

    @Test("A frame without rects (unknown) makes every cell a candidate")
    func unknownDamage() {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        let frame = LosslessFrames.code()
        _ = encoder.update(from: frame)
        encoder.note(nil)
        #expect(encoder.update(from: LosslessFrames.poked(frame, x: 250, y: 120), sweep: false).changedCells == 1)
    }

    @Test("After a refresh request, everything goes again")
    func invalidate() {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        let frame = LosslessFrames.code()
        _ = encoder.update(from: frame)
        encoder.invalidate()
        #expect(!encoder.isComplete)
        #expect(encoder.update(from: frame, sweep: false).changedCells == 8)
    }

    @Test("Changed cells next to each other in a row go as one piece, up to the limit")
    func runs() {
        let encoder = LosslessEncoder(width: 64 * 20, height: 128, cell: 64)
        var changed = [Bool](repeating: false, count: encoder.grid.count)
        for column in [0, 1, 2, 5] { changed[column] = true }
        for column in 0..<20 { changed[20 + column] = true }
        let rects = encoder.runs(changed)
        #expect(rects == [
            TileRect(x: 0, y: 0, width: 192, height: 64),
            TileRect(x: 320, y: 0, width: 64, height: 64),
            TileRect(x: 0, y: 64, width: 64 * LosslessEncoder.maxRunCells, height: 64),
            TileRect(x: 64 * LosslessEncoder.maxRunCells, y: 64, width: 64 * (20 - LosslessEncoder.maxRunCells), height: 64),
        ])
    }

    @Test("Pieces are grouped in messages of about 2 MB, never split")
    func grouping() {
        let piece = TileUpdate.Tile(rect: TileRect(x: 0, y: 0, width: 256, height: 256), encoding: .raw, bytes: Data(count: 256 * 256 * 4))
        let messages = LosslessEncoder.group(Array(repeating: piece, count: 20))
        #expect(messages.reduce(0) { $0 + $1.count } == 20)
        for message in messages {
            let size = TileUpdate(sequence: 0, captureTime: 0, flags: [], tiles: message).payloadSize
            #expect(size <= LosslessEncoder.targetMessageBytes || message.count == 1)
            #expect(size <= Int(MessageType.tileUpdate.maximumPayload))
        }
    }

    @Test("Through the wire and the decoder, the canvas becomes the frame byte for byte, then follows a change")
    func roundTrip() throws {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        let canvas = TileCanvas(width: 256, height: 128)
        var sequence: UInt32 = 0
        let frame = LosslessFrames.code()
        try LosslessFrames.apply(encoder.update(from: frame).messages, to: canvas, sequence: &sequence)
        #expect(canvas.matches(frame))
        let changed = LosslessFrames.poked(frame, x: 200, y: 10)
        encoder.markAllCandidates()
        try LosslessFrames.apply(encoder.update(from: changed).messages, to: canvas, sequence: &sequence)
        #expect(canvas.matches(changed))
        #expect(!canvas.matches(frame))
        #expect(canvas.verify(VerifyRequest(sequence: sequence, cell: 64, hashes: encoder.hashes())).isExact)
    }

    @Test("A screen of one color goes as 4 bytes per piece")
    func solid() throws {
        let buffer = try #require(PixelBuffers.makeBuffer(width: 256, height: 128))
        CVPixelBufferLockBaseAddress(buffer, [])
        var color: UInt32 = 0xFF1E_1E1E
        memset_pattern4(CVPixelBufferGetBaseAddress(buffer)!, &color, CVPixelBufferGetDataSize(buffer))
        CVPixelBufferUnlockBaseAddress(buffer, [])
        let pieces = LosslessEncoder(width: 256, height: 128, cell: 64).update(from: buffer).messages.flatMap { $0 }
        #expect(pieces.allSatisfy { $0.encoding == .solid && $0.bytes.count == 4 })
    }

    @Test("Another size or format is not compared (nothing goes)")
    func wrongFrame() {
        let encoder = LosslessEncoder(width: 256, height: 128, cell: 64)
        #expect(encoder.update(from: LosslessFrames.code(128, 128)).changedCells == 0)
        #expect(encoder.update(from: PixelBuffers.makeBuffer(width: 256, height: 128, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)!).changedCells == 0)
    }
}

@Suite("Lossless mode: the offer, the hashes and the inbox (#19)")
struct LosslessSessionPartsTests {
    let offer = VideoOffer(codec: .hevc, width: 256, height: 128, mode: .lossless, cell: 64)

    func update(_ rects: [TileRect]) -> TileUpdate {
        TileUpdate(sequence: 0, captureTime: 0, flags: .last, tiles: rects.map { .init(rect: $0, encoding: .solid, bytes: Data(count: 4)) })
    }

    @Test("The offer: a lossless grid of 16 to 512 px; video without cells")
    func offerRefusals() {
        #expect(offer.refusal(maximum: .iMacRetina4K) == nil)
        #expect(offer.grid == TileGrid(width: 256, height: 128, cell: 64))
        for cell in [nil, 8, 1024] as [Int?] {
            #expect(VideoOffer(codec: .hevc, width: 256, height: 128, mode: .lossless, cell: cell).refusal(maximum: .iMacRetina4K) != nil, "\(String(describing: cell))")
        }
        #expect(VideoOffer(codec: .hevc, width: 256, height: 128, cell: 64).refusal(maximum: .iMacRetina4K) != nil)
        #expect(VideoOffer(codec: .hevc, width: 256, height: 128).grid == nil)
    }

    @Test("Pieces on the grid and inside the picture pass; anything else is refused before decompressing")
    func pieceChecks() throws {
        try offer.check(update([TileRect(x: 0, y: 0, width: 128, height: 64), TileRect(x: 192, y: 64, width: 64, height: 64)]))
        for rect in [
            TileRect(x: 1, y: 0, width: 64, height: 64),
            TileRect(x: 0, y: 0, width: 65, height: 64),
            TileRect(x: 192, y: 64, width: 128, height: 64),
            TileRect(x: 0, y: 128, width: 64, height: 64),
        ] {
            #expect(throws: SessionError.self, "\(rect)") { try offer.check(update([rect])) }
        }
        // More area than the picture, even if each piece fits.
        #expect(throws: SessionError.self) { try offer.check(update(Array(repeating: TileRect(x: 0, y: 0, width: 256, height: 128), count: 2))) }
        // A video session takes no pieces, and a lossless one no video.
        #expect(throws: SessionError.self) { try VideoOffer(codec: .hevc, width: 256, height: 128).check(update([TileRect(x: 0, y: 0, width: 64, height: 64)])) }
        let frame = VideoFrame(codec: .hevc, flags: [], sequence: 0, captureTime: 0, rect: TileRect(x: 0, y: 0, width: 256, height: 128), parameterSets: [], nalUnits: Data())
        #expect(throws: SessionError.self) { try offer.check(frame) }
    }

    @Test("A receiver from before 0.9.0 echoes the offer without the lossless fields: told apart from a refusal")
    func olderReceiver() {
        var echoed = offer
        echoed.mode = nil
        echoed.cell = nil
        #expect(echoed != offer)
        #expect(offer.matchesIgnoringLossless(echoed))
        #expect(!offer.matchesIgnoringLossless(VideoOffer(codec: .hevc, width: 128, height: 128)))
    }

    @Test("Hashes: equal pictures, equal hashes; one changed byte, one different cell")
    func hashes() {
        let grid = TileGrid(width: 256, height: 128, cell: 64)
        func hashes(_ buffer: CVPixelBuffer) -> [UInt64] {
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
            return CellHash.hashes(CVPixelBufferGetBaseAddress(buffer)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), grid: grid)
        }
        let frame = LosslessFrames.code()
        #expect(hashes(frame) == hashes(LosslessFrames.code()))
        let request = VerifyRequest(sequence: 3, cell: 64, hashes: hashes(frame))
        let result = VerifyResult.compare(hashes(LosslessFrames.poked(frame, x: 130, y: 70)), request)
        #expect(result.mismatched == 1 && result.firstMismatch == 6 && result.cells == 8)
        #expect(VerifyResult.compare(hashes(frame), request).isExact)
    }

    @Test("The inbox keeps the order, and gives up past its limit (the whole picture is asked again)")
    func inbox() {
        let inbox = LosslessInbox(limit: 100)
        let tiles = { (sequence: UInt32, bytes: Int) in
            LosslessItem.tiles(DecodedTiles(sequence: sequence, captureTime: 0, isLast: true, rects: [], offsets: [], pixels: Data(count: bytes), decodedAt: 0, decodeMilliseconds: 0))
        }
        #expect(inbox.put(tiles(1, 40)))
        #expect(inbox.put(.verify(VerifyRequest(sequence: 1, cell: 64, hashes: [1]), reply: { _ in })))
        #expect(inbox.put(tiles(2, 40)))
        let items = inbox.takeAll()
        #expect(items.count == 3)
        if case .tiles(let first) = items[0], case .verify = items[1], case .tiles(let last) = items[2] {
            #expect(first.sequence == 1 && last.sequence == 2)
        } else {
            Issue.record("ordem errada")
        }
        #expect(inbox.isEmpty)
        #expect(inbox.put(tiles(3, 60)))
        #expect(!inbox.put(tiles(4, 60)))
        #expect(inbox.isEmpty)
    }

    @Test("The lossless mode captures BGRA; video keeps the encoder's format")
    func capture() {
        #expect(CaptureSettings(for: .phase1, mode: .lossless).input == .bgra)
        #expect(CaptureSettings(for: .phase1).input == EncoderConfiguration.phase1.input)
    }
}
