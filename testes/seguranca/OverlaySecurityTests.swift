import Foundation
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import TestSupport

/// The overlay's messages (#11) come from the network: numbers out of shape are refused by the
/// parser, nothing is taken outside a session, memory stays bounded, and the message carries only
/// numbers and the kind of interface.
@Suite("Overlay refuses what it should", .serialized)
struct OverlaySecurityTests {
    /// What the receiver did with the overlay's messages.
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: VideoSessionReceiver?
        private var shown: [Bool] = []

        func keep(_ receiver: VideoSessionReceiver) { lock.withLock { kept = receiver } }
        func overlay(_ show: Bool) { lock.withLock { shown.append(show) } }
        var receiver: VideoSessionReceiver? { lock.withLock { kept } }
        var commands: [Bool] { lock.withLock { shown } }
    }

    /// A sender's numbers with one field out of shape, encoded as they would arrive.
    static func malformedStats() throws -> [(String, Data)] {
        func encoded(_ change: (inout SenderStats) -> Void) throws -> Data {
            var stats = OverlaySamples.senderStats()
            change(&stats)
            return try JSONEncoder().encode(stats)
        }
        let valid = String(decoding: try JSONEncoder().encode(OverlaySamples.senderStats(megabits: 12.5)), as: UTF8.self)
        return [
            ("não é JSON", Data("{não é json".utf8)),
            ("sem o segundo", Data(#"{"interface":"Wi-Fi (en0)"}"#.utf8)),
            ("contagem negativa", try encoded { $0.snapshot.framesCaptured = -1 }),
            ("contagem enorme", try encoded { $0.snapshot.framesSent = 1_000_000 }),
            ("keyframes negativos", try encoded { $0.snapshot.keyFrames = -3 }),
            ("fila negativa", try encoded { $0.snapshot.queuedBytes = -1 }),
            ("bitrate negativo", try encoded { $0.snapshot.megabits = -1 }),
            ("atraso absurdo", try encoded { $0.snapshot.captureToDisplayedP95 = 2e9 }),
            ("atraso negativo absurdo", try encoded { $0.snapshot.captureToEncodedP50 = -2e9 }),
            ("atraso que não cabe num Double", Data(valid.replacingOccurrences(of: #""captureToEncodedP50":14"#, with: #""captureToEncodedP50":-1e400"#).utf8)),
            ("incerteza do relógio negativa", try encoded { $0.snapshot.clockUncertainty = -1 }),
            ("interface longa", try encoded { $0.interface = String(repeating: "x", count: SenderStats.maxInterfaceLength + 1) }),
            ("número que não cabe num Double", Data(valid.replacingOccurrences(of: "12.5", with: "1e400").utf8)),
            ("mudanças da tela negativas", try encoded { var damage = DamageInterval(); damage.missedAsPixels = -1; $0.snapshot.damage = damage }),
            ("escala absurda", try encoded { var damage = DamageInterval(); damage.scaleFactor = 1e6; $0.snapshot.damage = damage }),
            ("leitura do monitor negativa", try encoded { var damage = DamageInterval(); damage.missedAsDisplayPixels = -1; $0.snapshot.damage = damage }),
            ("redução absurda", try encoded { var damage = DamageInterval(); damage.outputScale = 1e6; $0.snapshot.damage = damage }),
            ("redução zero", try encoded { var damage = DamageInterval(); damage.outputScale = 0; $0.snapshot.damage = damage }),
        ]
    }

    @Test("The sender's numbers out of shape are refused by the parser")
    func malformedSenderStats() throws {
        for (name, payload) in try Self.malformedStats() {
            #expect(throws: ProtocolError.self, "\(name)") {
                try Message(frame: Frame(type: .senderStats, payload: payload))
            }
        }
    }

    @Test("An overlay command out of shape is refused by the parser")
    func malformedOverlay() {
        for payload in ["{não é json", "{}", "[]", #"{"show":"sim"}"#, #"{"show":1}"#] {
            #expect(throws: ProtocolError.self, "\(payload)") {
                try Message(frame: Frame(type: .overlay, payload: Data(payload.utf8)))
            }
        }
    }

    @Test("Only numbers and the interface travel: the message has no other field")
    func onlyNumbers() throws {
        let json = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(OverlaySamples.senderStats())) as? [String: Any])
        #expect(Set(json.keys) == ["snapshot", "interface"])
        let snapshot = json["snapshot"] as? [String: Any] ?? [:]
        #expect(!snapshot.isEmpty)
        #expect(snapshot.values.allSatisfy { $0 is NSNumber }, "só números no segundo do emissor")
    }

    @Test("Before the hello, the sender's numbers and the overlay command are ignored; inside the session, taken")
    func onlyWithinASession() async throws {
        let seen = Seen()
        let pair = try await LoopbackPair.videoReceiver(
            options: .init(maximum: .iMacRetina4K, reportInterval: 0.2),
            onAccept: { seen.keep($0) },
            onOverlay: { seen.overlay($0) }
        )
        defer { pair.stop() }
        let sender = try VideoSessionSecurityTests.FakeSender(pair)
        sender.connection.send(.senderStats(OverlaySamples.senderStats()))
        sender.connection.send(.overlay(OverlayCommand(show: true)))
        sender.hello(VideoSessionSecurityTests.offer)
        #expect(await sender.waitForReply()?.video == VideoSessionSecurityTests.offer)
        let receiver = try #require(seen.receiver)
        #expect(receiver.overlayStats().sender.isEmpty)
        #expect(seen.commands.isEmpty)

        sender.connection.send(.senderStats(OverlaySamples.senderStats()))
        sender.connection.send(.overlay(OverlayCommand(show: true)))
        try await roundTrip(sender)
        #expect(receiver.overlayStats().sender.count == 1)
        #expect(seen.commands == [true])
    }

    @Test("Many seconds from the sender: only the last five are kept")
    func boundedHistory() async throws {
        let seen = Seen()
        let pair = try await LoopbackPair.videoReceiver(options: .init(maximum: .iMacRetina4K, reportInterval: 0.2), onAccept: { seen.keep($0) })
        defer { pair.stop() }
        let sender = try VideoSessionSecurityTests.FakeSender(pair)
        sender.hello(VideoSessionSecurityTests.offer)
        #expect(await sender.waitForReply()?.video == VideoSessionSecurityTests.offer)
        for second in 1...200 {
            sender.connection.send(.senderStats(SenderStats(snapshot: OverlaySamples.snapshot(second: Double(second)), interface: "cabo (en5)")))
        }
        try await roundTrip(sender)
        let kept = try #require(seen.receiver).overlayStats().sender
        #expect(kept.map(\.snapshot.seconds) == [196, 197, 198, 199, 200])
    }

    @Test("Numbers out of shape inside the session close the connection")
    func malformedClosesTheSession() async throws {
        let ended = VideoSessionSecurityTests.Outcome()
        let pair = try await LoopbackPair.videoReceiver(options: .init(maximum: .iMacRetina4K, reportInterval: 0.2), onEnd: { ended.ended($0) })
        defer { pair.stop() }
        let sender = try VideoSessionSecurityTests.FakeSender(pair)
        sender.hello(VideoSessionSecurityTests.offer)
        #expect(await sender.waitForReply()?.video == VideoSessionSecurityTests.offer)
        var bad = OverlaySamples.senderStats()
        bad.snapshot.framesDropped = -5
        // Encoding does not check: only what arrives is checked.
        sender.connection.send(.senderStats(bad))
        #expect(await sender.waitForClose())
        let deadline = Date().addingTimeInterval(5)
        while ended.summary == nil && Date() < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ended.summary?.error != nil, "o receptor não registrou a violação")
    }

    @Test("A delay a little below zero inside the session is taken, and the session goes on (#19)")
    func negativeDelayKeepsTheSession() async throws {
        let seen = Seen()
        let pair = try await LoopbackPair.videoReceiver(options: .init(maximum: .iMacRetina4K, reportInterval: 0.2), onAccept: { seen.keep($0) })
        defer { pair.stop() }
        let sender = try VideoSessionSecurityTests.FakeSender(pair)
        sender.hello(VideoSessionSecurityTests.offer)
        #expect(await sender.waitForReply()?.video == VideoSessionSecurityTests.offer)
        // Fictitious, the size of the two lossless sessions that dropped.
        for (second, encode) in [(1.0, -8.3), (2.0, -10.3)] {
            sender.connection.send(.senderStats(SenderStats(snapshot: OverlaySamples.snapshot(second: second, encode: encode), interface: "cabo (en7)")))
        }
        try await roundTrip(sender)
        let kept = try #require(seen.receiver).overlayStats().sender
        #expect(kept.map(\.snapshot.captureToEncodedP50) == [-8.3, -10.3])
    }

    /// A ping and its pong: everything sent before it was handled.
    private func roundTrip(_ sender: VideoSessionSecurityTests.FakeSender) async throws {
        sender.connection.send(.ping(Ping(sequence: 99, sentAt: MonotonicClock.now())))
        let answered = await sender.events.wait { $0.messages.contains { if case .pong(let pong) = $0 { pong.sequence == 99 } else { false } } }
        try #require(answered, "o receptor não respondeu ao ping")
    }
}
