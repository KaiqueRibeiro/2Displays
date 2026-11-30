import Foundation
import SyntheticFrames
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import TestSupport

/// The receiver app's own service (`ReceiverService`), on loopback and without Bonjour: who gets
/// the screen, who is refused and when the screen frees up. Synthetic frames, the real
/// VideoToolbox and the real transport, over TLS with a fictitious pairing key; never the screen.
@Suite("Receiver app's service on loopback", .serialized)
struct ReceiverServiceLoopbackTests {
    /// A fresh fictitious pair for each test.
    let pairing = PairingFixture()

    static let receiverOptions = VideoSessionReceiver.Options(maximum: .iMacRetina4K, reportInterval: 0.2, displayDeadline: 0.3)

    static let configuration = VideoSessionSender.Configuration(
        encoder: EncoderConfiguration(codec: .hevc, width: 1280, height: 720, megabits: 8, lowLatency: false, input: .yuv420v),
        drop: DropPolicy(), pingInterval: 0.05, responseTimeout: 5, snapshotInterval: 0.2
    )

    /// What the app would get from the service.
    final class AppEvents: @unchecked Sendable {
        private let lock = NSLock()
        private var offers: [VideoOffer] = []
        private var summaries: [VideoSessionReceiver.Summary] = []
        private var overlayCommands: [Bool] = []
        private var lastReceiver: VideoSessionReceiver?

        var callbacks: ReceiverService.Callbacks {
            .init(
                started: { offer, _, receiver in
                    self.lock.withLock {
                        self.offers.append(offer)
                        self.lastReceiver = receiver
                    }
                },
                ended: { summary in self.lock.withLock { self.summaries.append(summary) } },
                overlay: { show in self.lock.withLock { self.overlayCommands.append(show) } }
            )
        }

        var started: [VideoOffer] { lock.withLock { offers } }
        var ended: [VideoSessionReceiver.Summary] { lock.withLock { summaries } }
        var overlays: [Bool] { lock.withLock { overlayCommands } }
        var receiver: VideoSessionReceiver? { lock.withLock { lastReceiver } }
    }

    func startService(_ events: AppEvents) async throws -> (ReceiverService, UInt16) {
        let service = ReceiverService(options: Self.receiverOptions, store: pairing.receiver, callbacks: events.callbacks)
        let port = try await service.start(listening: .init(port: 0))
        return (service, port)
    }

    func sender(port: UInt16) throws -> VideoSessionSender {
        let connection = try MessageConnection.connect(host: "127.0.0.1", port: port, security: pairing.senderSecurity)
        return try VideoSessionSender(configuration: Self.configuration, connection: connection, hello: FakeSystem.sender())
    }

    func capture() -> SyntheticCaptureSource {
        SyntheticCaptureSource(width: 1280, height: 720, input: .yuv420v, frames: 60)
    }

    /// Polls until `condition` holds or `timeout` passes; returns whether it held.
    func eventually(timeout: Double = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("A sender gets the screen: the offer is accepted, the frames arrive, and the end frees the screen")
    func admitsASender() async throws {
        let events = AppEvents()
        let (service, port) = try await startService(events)
        defer { service.stop() }

        let sender = try sender(port: port)
        let reply = try await sender.start(source: capture())
        #expect(reply.refusal == nil, "recusado: \(reply.refusal ?? "")")
        #expect(reply.video == sender.offer)
        #expect(await eventually { events.started.count == 1 }, "o app não soube do começo da sessão")
        #expect(events.started.first == sender.offer)
        #expect(service.slot.isTaken)
        #expect(await eventually { service.frames.take() != nil }, "nenhum quadro decodificado chegou ao app")

        await sender.stop(reason: "fim do teste")
        #expect(await eventually { events.ended.count == 1 }, "o app não soube do fim da sessão")
        #expect(events.ended.first?.greeted == true)
        #expect(events.ended.first?.error == nil, "\(events.ended.first?.error ?? "")")
        #expect(!service.slot.isTaken)
    }

    @Test("While a session is on, another sender is refused as busy; after it ends, the next gets the screen")
    func oneSessionAtATime() async throws {
        let events = AppEvents()
        let (service, port) = try await startService(events)
        defer { service.stop() }

        let first = try sender(port: port)
        let firstReply = try await first.start(source: capture())
        #expect(firstReply.video == first.offer)

        let second = try sender(port: port)
        await #expect(throws: SessionError.refused(SessionSlot.busyReason)) {
            _ = try await second.start(source: capture())
        }
        #expect(events.started.count == 1)
        #expect(service.slot.isTaken, "a recusa do segundo não pode liberar a tela do primeiro")

        await first.stop(reason: "fim do teste")
        #expect(await eventually { events.ended.count == 1 })
        #expect(!service.slot.isTaken)

        let third = try sender(port: port)
        let thirdReply = try await third.start(source: capture())
        #expect(thirdReply.refusal == nil, "recusado: \(thirdReply.refusal ?? "")")
        #expect(thirdReply.video == third.offer)
        #expect(await eventually { events.started.count == 2 })
        await third.stop(reason: "fim do teste")
        #expect(await eventually { events.ended.count == 2 })
        // The refused sender never got the screen, so it never ended a session in the app.
        #expect(events.ended.allSatisfy { $0.greeted })
    }

    /// Frames for longer than any round below: the session is always cut in the middle of the video.
    func longCapture() -> SyntheticCaptureSource {
        SyntheticCaptureSource(width: 1280, height: 720, input: .yuv420v, frames: 600)
    }

    @Test("Ending from the MacBook in the middle of the video is a normal end for the iMac, every time")
    func senderEndsMidStream() async throws {
        let events = AppEvents()
        let (service, port) = try await startService(events)
        defer { service.stop() }
        for round in 1...8 {
            let sender = try sender(port: port)
            _ = try await sender.start(source: longCapture())
            try await Task.sleep(for: .milliseconds(150 + 50 * round))
            await sender.stop(reason: "fim do teste")
            #expect(await eventually { events.ended.count == round }, "rodada \(round): o app não soube do fim")
            // The app shows "Conexão encerrada pelo MacBook." only when there is no error.
            #expect(events.ended.last?.error == nil, "rodada \(round): o iMac viu “\(events.ended.last?.error ?? "")”")
        }
    }

    @Test("The overlay (#11): the sender's seconds and the iMac's own counts arrive, the checkbox reaches the app, and nothing personal shows")
    func overlay() async throws {
        let events = AppEvents()
        let (service, port) = try await startService(events)
        defer { service.stop() }
        let sender = try sender(port: port)
        _ = try await sender.start(source: longCapture())
        #expect(await eventually { events.receiver != nil }, "o app não recebeu a sessão")
        let receiver = try #require(events.receiver)
        sender.setOverlay(true)

        // Plays the screen like the app: each decoded frame "displayed" as it comes.
        var stats = OverlayStats()
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            if let video = service.frames.take() { receiver.markDisplayed(sequence: video.sequence, at: MonotonicClock.now()) }
            stats = receiver.overlayStats()
            if stats.sender.count >= 3, stats.displayedFPS > 0, events.overlays == [true] { break }
            try await Task.sleep(for: .milliseconds(4))
        }
        #expect(events.overlays == [true], "a caixa do MacBook não chegou ao app")
        #expect((3...5).contains(stats.sender.count), "segundos do emissor: \(stats.sender.count)")
        for second in stats.sender { #expect(throws: Never.self) { try second.validate() } }
        let last = try #require(stats.sender.last)
        #expect(last.snapshot.framesCaptured > 0)
        #expect(last.interface?.hasPrefix("loopback") == true, "\(last.interface ?? "sem interface")")
        // A second's count, not the session's: at 60 per second, only a burst after a hiccup passes 60
        // (the window itself is checked with a hand-moved clock in the unit tests).
        #expect((1...90).contains(stats.receivedFPS), "recebidos/s \(stats.receivedFPS)")
        #expect(stats.decodedFPS > 0 && stats.displayedFPS > 0)
        #expect(stats.decodeMilliseconds != nil && stats.decodeMaxMilliseconds != nil)

        let lines = OverlayText.lines(stats)
        #expect(lines.count == 9)
        #expect(lines.last == "Rede        \(last.interface ?? "")")
        // Nothing personal: no user or computer name, no IP address. Only the count is printed.
        let text = lines.joined(separator: "\n")
        let personal = [NSUserName(), NSFullUserName(), Host.current().localizedName ?? "", ProcessInfo.processInfo.hostName].filter { $0.count >= 3 }
        #expect(personal.filter { text.contains($0) }.count == 0, "o overlay mostra um nome pessoal")
        #expect(text.range(of: #"\d+\.\d+\.\d+\.\d+"#, options: .regularExpression) == nil, "o overlay mostra um endereço")

        sender.setOverlay(false)
        #expect(await eventually { events.overlays == [true, false] })
        await sender.stop(reason: "fim do teste")
        #expect(await eventually { events.ended.count == 1 })
    }

    @Test("The iMac closing in the middle of the video is the receiver closing for the MacBook, every time")
    func receiverEndsMidStream() async throws {
        for round in 1...5 {
            let events = AppEvents()
            let (service, port) = try await startService(events)
            let sender = try sender(port: port)
            let log = VideoSessionLoopbackTests.SenderLog()
            _ = try await sender.start(source: longCapture(), onEnd: { log.ended($0) })
            try await Task.sleep(for: .milliseconds(150 + 50 * round))
            service.stop()
            #expect(await eventually { log.summary != nil }, "rodada \(round): a sessão do MacBook não terminou")
            #expect(log.summary?.endReason == ConnectionError.peerClosed.description, "rodada \(round): o MacBook viu “\(log.summary?.endReason ?? "")”")
        }
    }
}
