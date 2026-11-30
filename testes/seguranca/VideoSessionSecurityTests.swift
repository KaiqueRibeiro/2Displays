import Foundation
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import TwoDisplaysSenderCore
import TestSupport

/// The receiver app takes video from the network: until the pairing (#10), anyone on the network
/// can connect. Only the agreed video is decoded; everything else closes the connection.
@Suite("Video session refuses what was not agreed", .serialized)
struct VideoSessionSecurityTests {
    static let offer = VideoOffer(codec: .hevc, width: 640, height: 360)

    /// What the receiver did, from its callbacks.
    final class Outcome: @unchecked Sendable {
        private let lock = NSLock()
        private var decodedCount = 0
        private var summaries: [VideoSessionReceiver.Summary] = []

        func decoded() { lock.withLock { decodedCount += 1 } }
        func ended(_ summary: VideoSessionReceiver.Summary) { lock.withLock { summaries.append(summary) } }
        var decodedFrames: Int { lock.withLock { decodedCount } }
        var summary: VideoSessionReceiver.Summary? { lock.withLock { summaries.first } }
    }

    /// A sender written by hand: it sends whatever the test wants.
    struct FakeSender {
        let connection: MessageConnection
        let events = EventCollector()

        init(_ pair: LoopbackPair) throws {
            connection = try pair.connect()
            let events = self.events
            connection.start { events.record($0) }
        }

        func hello(_ offer: VideoOffer?) {
            var hello = FakeSystem.sender()
            hello.video = offer
            connection.send(.hello(hello))
        }

        var reply: Hello? {
            events.messages.compactMap { if case .hello(let hello) = $0 { hello } else { nil } }.first
        }

        func waitForReply() async -> Hello? {
            await events.wait { $0.messages.contains { if case .hello = $0 { true } else { false } } }
            return reply
        }

        func waitForClose() async -> Bool {
            await events.wait { $0.closedError != nil }
        }
    }

    func receiver(admit: @escaping @Sendable (Hello) -> String? = { _ in nil }) async throws -> (LoopbackPair, Outcome) {
        let outcome = Outcome()
        let pair = try await LoopbackPair.videoReceiver(
            options: .init(maximum: .iMacRetina4K, reportInterval: 0.2),
            admit: admit,
            onDecoded: { _, _ in outcome.decoded() },
            onEnd: { outcome.ended($0) }
        )
        return (pair, outcome)
    }

    func waitForEnd(_ outcome: Outcome) async -> VideoSessionReceiver.Summary? {
        let deadline = Date().addingTimeInterval(5)
        while outcome.summary == nil && Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        return outcome.summary
    }

    static func sampleFrames() async throws -> [VideoFrame] {
        try await CodecSamples.frames(count: 3, configuration: CodecSamples.configuration(width: offer.width, height: offer.height))
    }

    @Test("A frame larger than the agreed size closes the session before anything is decoded")
    func largerFrame() async throws {
        let (pair, outcome) = try await receiver()
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        sender.hello(Self.offer)
        #expect(await sender.waitForReply()?.video == Self.offer)

        var frame = try await Self.sampleFrames()[0]
        frame.rect = TileRect(x: 0, y: 0, width: 1280, height: 720)
        sender.connection.send(.videoFrame(frame))
        #expect(await sender.waitForClose())
        let summary = await waitForEnd(outcome)
        #expect(summary?.greeted == true)
        #expect(summary?.error?.contains("fora do combinado") == true, "\(String(describing: summary?.error))")
        #expect(outcome.decodedFrames == 0)
    }

    @Test("Another codec, other tiles or a rectangle off the picture close the session", arguments: ["codec", "faixas", "posição"])
    func otherVideo(_ change: String) async throws {
        let (pair, outcome) = try await receiver()
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        sender.hello(Self.offer)
        _ = await sender.waitForReply()

        var frame = try await Self.sampleFrames()[0]
        switch change {
        case "codec": frame.codec = .h264
        case "faixas": frame.tileCount = 2
        default: frame.rect = TileRect(x: 2, y: 0, width: 640, height: 360)
        }
        sender.connection.send(.videoFrame(frame))
        #expect(await sender.waitForClose())
        #expect(await waitForEnd(outcome)?.error?.contains("fora do combinado") == true)
        #expect(outcome.decodedFrames == 0)
    }

    @Test("Parameter sets for a larger picture than agreed close the session before the decoder is created")
    func largerParameterSets() async throws {
        let (pair, outcome) = try await receiver()
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        let small = VideoOffer(codec: .hevc, width: 320, height: 180)
        sender.hello(small)
        #expect(await sender.waitForReply()?.video == small)

        // A real 640×360 key frame that claims to be 320×180.
        var frame = try await Self.sampleFrames()[0]
        #expect(frame.isKeyFrame)
        frame.rect = TileRect(x: 0, y: 0, width: 320, height: 180)
        sender.connection.send(.videoFrame(frame))
        #expect(await sender.waitForClose())
        let summary = await waitForEnd(outcome)
        #expect(summary?.error?.contains("parâmetros do codec declaram 640×360") == true, "\(String(describing: summary?.error))")
        #expect(outcome.decodedFrames == 0)
    }

    @Test("Video before the hello closes the connection, and it never counts as a session")
    func videoBeforeHello() async throws {
        let (pair, outcome) = try await receiver()
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        sender.connection.send(.videoFrame(try await Self.sampleFrames()[0]))
        #expect(await sender.waitForClose())
        let summary = await waitForEnd(outcome)
        #expect(summary?.greeted == false)
        #expect(summary?.error?.contains("antes da apresentação") == true)
        #expect(outcome.decodedFrames == 0)
    }

    @Test("A picture above the receiver's screen, or no offer at all (a probe), is refused with the reason")
    func refusedOffers() async throws {
        for (offer, reason) in [(VideoOffer(codec: .hevc, width: 8192, height: 4608), "passa do máximo"), (nil, "não propôs vídeo")] {
            let (pair, outcome) = try await receiver()
            defer { pair.stop() }
            let sender = try FakeSender(pair)
            sender.hello(offer)
            let reply = await sender.waitForReply()
            #expect(reply?.video == nil)
            #expect(reply?.refusal?.contains(reason) == true, "\(String(describing: reply?.refusal))")
            #expect(await sender.waitForClose())
            #expect(await waitForEnd(outcome)?.greeted == false)
        }
    }

    @Test("While a session is on, another sender is refused")
    func busy() async throws {
        let (pair, outcome) = try await receiver(admit: { _ in "o iMac já está mostrando outra sessão" })
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        sender.hello(Self.offer)
        #expect(await sender.waitForReply()?.refusal == "o iMac já está mostrando outra sessão")
        #expect(await sender.waitForClose())
        #expect(await waitForEnd(outcome)?.greeted == false)
    }

    @Test("A second hello in the same session closes it")
    func secondHello() async throws {
        let (pair, outcome) = try await receiver()
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        sender.hello(Self.offer)
        _ = await sender.waitForReply()
        sender.hello(VideoOffer(codec: .hevc, width: 4096, height: 2304))
        #expect(await sender.waitForClose())
        #expect(await waitForEnd(outcome)?.error?.contains("segunda apresentação") == true)
    }

    @Test("Garbage inside agreed frames never crashes the receiver, and the next key frame decodes again (fixed seed)")
    func garbageFrames() async throws {
        let (pair, outcome) = try await receiver()
        defer { pair.stop() }
        let sender = try FakeSender(pair)
        sender.hello(Self.offer)
        _ = await sender.waitForReply()
        let frames = try await Self.sampleFrames()
        sender.connection.send(.videoFrame(frames[0]))

        var random = SeededGenerator(seed: 0x7E1A_0901)
        for index in 0..<20 {
            var frame = frames[1]
            frame.sequence = UInt32(10 + index)
            let length = Int.random(in: 1...4000, using: &random)
            let body = (0..<length).map { _ in UInt8.random(in: 0...255, using: &random) }
            frame.nalUnits = NALUnits.join([Data([0x02, 0x01]) + Data(body)])
            sender.connection.send(.videoFrame(frame))
        }
        var fresh = frames[0]
        fresh.sequence = 100
        sender.connection.send(.videoFrame(fresh))

        let recovered = await sender.events.wait(timeout: 10) { _ in outcome.decodedFrames >= 2 }
        #expect(recovered, "decodificados: \(outcome.decodedFrames)")
        // Bad data is the decoder's problem, not a violation: the connection stays open.
        #expect(sender.events.closedError == nil)
        sender.connection.cancel()
    }
}

@Suite("The sender connects only to the receiver picked by name")
struct ReceiverSelectionTests {
    struct Found {
        var name: String
    }

    @Test("Nothing picked: no connection, even with a single receiver announced")
    func nothingPicked() {
        #expect(ReceiverSelection.target(among: [Found(name: "iMac de Exemplo")], name: \.name, chosen: nil) == nil)
        #expect(ReceiverSelection.target(among: [Found(name: "iMac de Exemplo")], name: \.name, chosen: "") == nil)
    }

    @Test("Only the exact name, and never when two receivers share it")
    func exactName() {
        let found = [Found(name: "iMac de Exemplo"), Found(name: "iMac de Exemplo (2)"), Found(name: "Outro Mac")]
        #expect(ReceiverSelection.target(among: found, name: \.name, chosen: "iMac de Exemplo")?.name == "iMac de Exemplo")
        #expect(ReceiverSelection.target(among: found, name: \.name, chosen: "iMac") == nil)
        #expect(ReceiverSelection.target(among: found, name: \.name, chosen: "imac de exemplo") == nil)
        let twins = [Found(name: "iMac de Exemplo"), Found(name: "iMac de Exemplo")]
        #expect(ReceiverSelection.target(among: twins, name: \.name, chosen: "iMac de Exemplo") == nil)
    }

    @Test("Conectar only with the paired iMac; Parear otherwise, or when the owner opened the pairing on it")
    func pairOrConnect() {
        typealias Selection = ReceiverSelection
        // Paired with this iMac, nothing open: connect.
        #expect(Selection.action(receiverID: "iMac", pairedID: "iMac", pairingOpen: false, justPaired: nil) == .connect)
        // Never paired, or paired with another iMac, or the iMac does not say who it is: pair.
        #expect(Selection.action(receiverID: "iMac", pairedID: nil, pairingOpen: false, justPaired: nil) == .pair)
        #expect(Selection.action(receiverID: "iMac", pairedID: "Outro iMac", pairingOpen: false, justPaired: nil) == .pair)
        #expect(Selection.action(receiverID: nil, pairedID: "iMac", pairingOpen: false, justPaired: nil) == .pair)
        // The owner pressed P on the iMac: pair again, even with the key kept.
        #expect(Selection.action(receiverID: "iMac", pairedID: "iMac", pairingOpen: true, justPaired: nil) == .pair)
        // Just paired: the pairing listener still on Bonjour does not turn the button back.
        #expect(Selection.action(receiverID: "iMac", pairedID: "iMac", pairingOpen: true, justPaired: "iMac") == .connect)
    }
}

@Suite("Capture, power and Bonjour stay out of the tests")
struct SessionGuardTests {
    @Test("Screen capture refuses to start")
    func capture() async {
        let source = ScreenCaptureSource(displayID: 1, settings: CaptureSettings(for: .phase1))
        await #expect(throws: TestEnvironmentError.self) { try await source.start { _ in } }
    }

    @Test("Keeping the screen awake is refused")
    func power() {
        #expect(throws: TestEnvironmentError.self) { _ = try PowerAssertion(reason: "teste") }
    }

    @Test("Watching Bonjour for receivers is refused")
    func watcher() {
        #expect(throws: TestEnvironmentError.self) { _ = try ServiceWatcher(roles: [TransportPolicy.receiverRole, TransportPolicy.pairingRole]) }
    }
}
