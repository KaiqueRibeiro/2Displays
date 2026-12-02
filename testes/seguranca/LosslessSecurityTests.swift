import CoreVideo
import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit
import TestSupport

/// The lossless pieces come from the network (#19): their shape is checked by the parser, their
/// place by the offer before anything is decompressed, and their size after. Anything off closes
/// the session.
@Suite("Lossless mode refuses what it should (#19)", .serialized)
struct LosslessSecurityTests {
    static let offer = VideoOffer(codec: .hevc, width: 256, height: 128, mode: .lossless, cell: 64)

    /// A tile update payload written by hand.
    static func payload(count: UInt16? = nil, flags: UInt8 = 1, tiles: [(x: UInt16, y: UInt16, w: UInt16, h: UInt16, encoding: UInt8, length: UInt32?, bytes: Data)], trailing: Data = Data()) -> Data {
        var writer = ByteWriter()
        writer.write(UInt32(1))
        writer.write(UInt64(2))
        writer.write(flags)
        writer.write(count ?? UInt16(tiles.count))
        for tile in tiles {
            for value in [tile.x, tile.y, tile.w, tile.h] { writer.write(value) }
            writer.write(tile.encoding)
            writer.write(tile.length ?? UInt32(tile.bytes.count))
            writer.write(tile.bytes)
        }
        writer.write(trailing)
        return writer.data
    }

    static let malformedPayloads: [(String, Data)] = [
        ("nenhum pedaço", payload(count: 0, tiles: [])),
        ("pedaços demais", payload(count: UInt16(TileUpdate.maxTiles + 1), tiles: [])),
        ("flag desconhecida", payload(flags: 0x80, tiles: [(0, 0, 64, 64, 3, nil, Data(count: 4))])),
        ("pedaço vazio", payload(tiles: [(0, 0, 0, 64, 3, nil, Data(count: 4))])),
        ("codificação desconhecida", payload(tiles: [(0, 0, 64, 64, 9, nil, Data(count: 4))])),
        ("cor sólida com 3 bytes", payload(tiles: [(0, 0, 64, 64, 3, nil, Data(count: 3))])),
        ("bruto do tamanho errado", payload(tiles: [(0, 0, 2, 2, 0, nil, Data(count: 15))])),
        ("comprimido maior que o bruto", payload(tiles: [(0, 0, 2, 2, 1, nil, Data(count: 16))])),
        ("comprimido vazio", payload(tiles: [(0, 0, 2, 2, 1, nil, Data())])),
        ("comprimento além do fim", payload(tiles: [(0, 0, 64, 64, 1, 5000, Data(count: 10))])),
        ("bytes sobrando", payload(tiles: [(0, 0, 64, 64, 3, nil, Data(count: 4))], trailing: Data([1]))),
        ("truncado", Data(count: 10)),
    ]

    @Test("Pieces out of shape are refused by the parser", arguments: LosslessSecurityTests.malformedPayloads)
    func malformed(_ name: String, _ payload: Data) {
        #expect(throws: ProtocolError.self, "\(name)") { try Message(frame: Frame(type: .tileUpdate, payload: payload)) }
    }

    @Test("Random payloads never crash the parser (fixed seed)")
    func fuzz() {
        var random = SeededGenerator(seed: 0x19_1055)
        for _ in 0..<3_000 {
            let count = Int.random(in: 0...300, using: &random)
            let bytes = Data((0..<count).map { _ in UInt8.random(in: 0...255, using: &random) })
            _ = try? Message(frame: Frame(type: .tileUpdate, payload: bytes))
            _ = try? Message(frame: Frame(type: .verify, payload: bytes))
            _ = try? Message(frame: Frame(type: .verifyResult, payload: bytes))
        }
    }

    @Test("Checks out of shape are refused by the parser")
    func malformedChecks() {
        var bad = ByteWriter()
        bad.write(UInt32(1))
        bad.write(UInt16(64))
        bad.write(UInt32(3))
        bad.write(UInt64(1))  // 1 hash where 3 were announced
        #expect(throws: ProtocolError.self) { try Message(frame: Frame(type: .verify, payload: bad.data)) }
        var tiny = ByteWriter()
        tiny.write(UInt32(1))
        tiny.write(UInt16(4))  // cells of 4 px
        tiny.write(UInt32(1))
        tiny.write(UInt64(1))
        #expect(throws: ProtocolError.self) { try Message(frame: Frame(type: .verify, payload: tiny.data)) }
        var result = ByteWriter()
        result.write(UInt32(1))
        result.write(UInt32(3))
        result.write(UInt32(4))  // 4 different of 3
        result.write(UInt32(bitPattern: -1))
        #expect(throws: ProtocolError.self) { try Message(frame: Frame(type: .verifyResult, payload: result.data)) }
    }

    // MARK: - In a session

    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var pieces = 0
        private var summaries: [VideoSessionReceiver.Summary] = []
        func tiles() { lock.withLock { pieces += 1 } }
        func ended(_ summary: VideoSessionReceiver.Summary) { lock.withLock { summaries.append(summary) } }
        var tileCount: Int { lock.withLock { pieces } }
        var summary: VideoSessionReceiver.Summary? { lock.withLock { summaries.first } }
    }

    func session(_ offer: VideoOffer = offer) async throws -> (LoopbackPair, VideoSessionSecurityTests.FakeSender, Seen) {
        let seen = Seen()
        let pair = try await LoopbackPair.videoReceiver(
            options: .init(maximum: .iMacRetina4K, reportInterval: 0.2),
            onTiles: { _ in seen.tiles() },
            onEnd: { seen.ended($0) }
        )
        let sender = try VideoSessionSecurityTests.FakeSender(pair)
        sender.hello(offer)
        #expect(await sender.waitForReply()?.video == offer)
        return (pair, sender, seen)
    }

    func expectClosed(_ sender: VideoSessionSecurityTests.FakeSender, _ seen: Seen, _ what: String) async {
        #expect(await sender.waitForClose(), "\(what): a conexão não fechou")
        let deadline = Date().addingTimeInterval(5)
        while seen.summary == nil && Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(seen.summary?.error != nil, "\(what): o receptor não registrou")
        #expect(seen.tileCount == 0, "\(what): um pedaço chegou à tela")
    }

    static func solid(_ rect: TileRect) -> TileUpdate {
        TileUpdate(sequence: 0, captureTime: 0, flags: .last, tiles: [.init(rect: rect, encoding: .solid, bytes: Data(count: 4))])
    }

    static let outsideRects = [TileRect(x: 1, y: 0, width: 64, height: 64), TileRect(x: 192, y: 64, width: 128, height: 64)]

    @Test("A piece off the grid or outside the picture closes the session before anything is decompressed", arguments: LosslessSecurityTests.outsideRects)
    func outsideOffer(_ rect: TileRect) async throws {
        let (pair, sender, seen) = try await session()
        defer { pair.stop() }
        sender.connection.send(.tileUpdate(Self.solid(rect)))
        await expectClosed(sender, seen, "\(rect)")
    }

    @Test("A piece that decompresses into another size closes the session")
    func wrongSize() async throws {
        // A 32×32 piece of code text, compressed, presented as 64×64.
        let small = LosslessFrames32.cell()
        var packed = [UInt8](repeating: 0, count: small.count)
        let written = small.withUnsafeBytes { input in packed.withUnsafeMutableBytes { TileCompressor(codec: .lz4).compress(input, into: $0) } }
        #expect(written > 0)
        let update = TileUpdate(sequence: 0, captureTime: 0, flags: .last, tiles: [.init(rect: TileRect(x: 0, y: 0, width: 64, height: 64), encoding: .lz4, bytes: Data(packed.prefix(written)))])
        let (pair, sender, seen) = try await session()
        defer { pair.stop() }
        sender.connection.send(.tileUpdate(update))
        await expectClosed(sender, seen, "tamanho errado")
    }

    @Test("Pieces in a video session, a check in a video session, and pieces before the hello close the connection")
    func wrongSession() async throws {
        let video = VideoOffer(codec: .hevc, width: 256, height: 128)
        do {
            let (pair, sender, seen) = try await session(video)
            defer { pair.stop() }
            sender.connection.send(.tileUpdate(Self.solid(TileRect(x: 0, y: 0, width: 64, height: 64))))
            await expectClosed(sender, seen, "pedaços em vídeo")
        }
        do {
            let (pair, sender, seen) = try await session(video)
            defer { pair.stop() }
            sender.connection.send(.verify(VerifyRequest(sequence: 0, cell: 64, hashes: [1])))
            await expectClosed(sender, seen, "conferência em vídeo")
        }
        do {
            let seen = Seen()
            let pair = try await LoopbackPair.videoReceiver(options: .init(maximum: .iMacRetina4K), onTiles: { _ in seen.tiles() }, onEnd: { seen.ended($0) })
            defer { pair.stop() }
            let sender = try VideoSessionSecurityTests.FakeSender(pair)
            sender.connection.send(.tileUpdate(Self.solid(TileRect(x: 0, y: 0, width: 64, height: 64))))
            #expect(await sender.waitForClose())
            #expect(seen.tileCount == 0)
        }
    }
}

/// A 32×32 BGRA cell of fictitious code text.
enum LosslessFrames32 {
    static func cell() -> [UInt8] {
        let buffer = PixelBuffers.makeBuffer(width: 32, height: 32)!
        SyntheticFrameSource(width: 32, height: 32, scrollFrames: 0).write(frame: 0, into: buffer)
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        var cell = [UInt8](repeating: 0, count: 32 * 32 * 4)
        cell.withUnsafeMutableBytes {
            TileBytes.extract(TileRect(x: 0, y: 0, width: 32, height: 32), from: CVPixelBufferGetBaseAddress(buffer)!, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), into: $0.baseAddress!)
        }
        return cell
    }
}
