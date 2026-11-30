import Foundation
import SyntheticFrames
import Testing
import TestSupport
import TwoDisplaysKit
import TwoDisplaysReceiverCore

/// Pairing then a session, with the receiver app's own service on loopback (#10): the window opens,
/// the MacBook pairs with the code the iMac "shows", the video listener comes back with the new
/// key, and synthetic video crosses it encrypted. Stores in memory, never the Keychain.
@Suite("Pairing and the encrypted session on loopback", .serialized)
struct PairingLoopbackTests {
    /// What the receiver app would show.
    final class Screen: @unchecked Sendable {
        private let lock = NSLock()
        private var codes: [(String, PairingIdentity)] = []
        private var results: [Result<PairedPeer, PairingError>] = []
        private var windowStates: [Bool] = []
        private var sessions = 0

        var callbacks: ReceiverService.Callbacks {
            .init(
                started: { _, _, _ in self.lock.withLock { self.sessions += 1 } },
                ended: { _ in },
                pairingWindow: { open in self.lock.withLock { self.windowStates.append(open) } },
                pairingCode: { code, sender in self.lock.withLock { self.codes.append((code, sender)) } },
                pairingEnded: { result in self.lock.withLock { self.results.append(result) } }
            )
        }

        var shownCodes: [(String, PairingIdentity)] { lock.withLock { codes } }
        var ended: [Result<PairedPeer, PairingError>] { lock.withLock { results } }
        var window: [Bool] { lock.withLock { windowStates } }
        var started: Int { lock.withLock { sessions } }
    }

    func eventually(timeout: Double = 10, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    @Test("Pair with the code on the iMac's screen, then stream encrypted with the new key")
    func pairThenStream() async throws {
        let screen = Screen()
        let receiverStore = MemoryPairingStore(deviceID: "iMac-ficticio")
        let service = ReceiverService(
            options: VideoSessionReceiver.Options(maximum: .iMacRetina4K, reportInterval: 0.2, displayDeadline: 0.3),
            store: receiverStore, callbacks: screen.callbacks
        )
        _ = try await service.start(listening: .init(port: 0))
        defer { service.stop() }
        #expect(try service.pairedPeer() == nil)

        // The owner presses P on the iMac.
        let pairingPort = try await service.openPairing(listening: .init(port: 0))
        #expect(service.window.isOpen)
        #expect(await eventually { screen.window == [true] })

        // On the MacBook: Parear, then the code read on the iMac.
        let macBook = PairingIdentity(id: "MacBook-ficticio", name: "MacBook fictício")
        let senderStore = MemoryPairingStore(deviceID: macBook.id)
        let initiator = PairingInitiator(connection: try MessageConnection.connect(host: "127.0.0.1", port: pairingPort), identity: macBook, store: senderStore)
        let challenge = try await initiator.start()
        #expect(challenge.receiver.id == "iMac-ficticio")
        #expect(await eventually { screen.shownCodes.count == 1 })
        let (code, asker) = screen.shownCodes[0]
        #expect(asker == macBook)
        let peer = try await initiator.confirm(code: PairingCrypto.displayed(code))

        // Both keep the same key, each with the other's identifier; the window closes.
        #expect(peer.id == "iMac-ficticio")
        let kept = try #require(try receiverStore.pairedPeer())
        #expect(kept.id == macBook.id && kept.name == macBook.name)
        #expect(kept.key == peer.key)
        #expect(try senderStore.pairedPeer() == peer)
        #expect(await eventually { screen.ended.count == 1 })
        #expect((try? screen.ended[0].get()) == kept)
        #expect(!service.window.isOpen)
        #expect(await eventually { screen.window == [true, false] })

        // The session, over TLS with the new key, on the restarted video listener.
        let port = try #require(service.port)
        let connection = try MessageConnection.connect(host: "127.0.0.1", port: port, security: .preSharedKey(PreSharedKey(identity: macBook.id, key: peer.key)))
        let sender = try VideoSessionSender(
            configuration: .init(
                encoder: EncoderConfiguration(codec: .hevc, width: 1280, height: 720, megabits: 8, lowLatency: false, input: .yuv420v),
                pingInterval: 0.05, responseTimeout: 5, snapshotInterval: 0.2
            ),
            connection: connection, hello: FakeSystem.sender()
        )
        let reply = try await sender.start(source: SyntheticCaptureSource(width: 1280, height: 720, input: .yuv420v, frames: 60))
        #expect(reply.video == sender.offer)
        let tls = try #require(connection.negotiatedTLS, "a sessão não está cifrada")
        #expect(tls.version == 0x0303)
        #expect(tls.cipherSuite == TransportPolicy.pskCipherSuite)
        #expect(await eventually { service.frames.take() != nil }, "nenhum quadro decodificado chegou")
        #expect(screen.started == 1)
        await sender.stop(reason: "fim do teste")
    }

    /// Whether a sender with `security` gets the reply hello (the TLS handshake passed).
    func handshake(port: UInt16, security: TransportSecurity) async -> Bool {
        guard let connection = try? MessageConnection.connect(host: "127.0.0.1", port: port, security: security),
              let sender = try? VideoSessionSender(
                configuration: .init(
                    encoder: EncoderConfiguration(codec: .hevc, width: 640, height: 360, megabits: 4, lowLatency: false, input: .yuv420v),
                    pingInterval: 0.05, responseTimeout: 3, connectTimeout: 5, snapshotInterval: 0.2
                ),
                connection: connection, hello: FakeSystem.sender()
              )
        else { return false }
        let passed = (try? await sender.start(source: SyntheticCaptureSource(width: 640, height: 360, input: .yuv420v, frames: 5))) != nil
        await sender.stop(reason: "fim do teste")
        return passed
    }

    @Test("Pairing again replaces the old pairing: the old key stops working, the new one works")
    func repairing() async throws {
        let old = PairingFixture()
        let screen = Screen()
        let service = ReceiverService(store: old.receiver, callbacks: screen.callbacks)
        _ = try await service.start(listening: .init(port: 0))
        defer { service.stop() }
        #expect(await handshake(port: try #require(service.port), security: old.senderSecurity), "a chave antiga devia funcionar antes")

        let newMac = PairingIdentity(id: "Outro-MacBook", name: "Outro MacBook")
        let pairingPort = try await service.openPairing(listening: .init(port: 0))
        let initiator = PairingInitiator(connection: try MessageConnection.connect(host: "127.0.0.1", port: pairingPort), identity: newMac, store: MemoryPairingStore(deviceID: newMac.id))
        _ = try await initiator.start()
        #expect(await eventually { screen.shownCodes.count == 1 })
        let peer = try await initiator.confirm(code: screen.shownCodes[0].0)
        #expect(await eventually { screen.ended.count == 1 })
        #expect(try old.receiver.pairedPeer()?.id == newMac.id)

        let port = try #require(service.port)
        #expect(!(await handshake(port: port, security: old.senderSecurity)), "a chave antiga ainda abre sessão")
        #expect(await handshake(port: port, security: .preSharedKey(PreSharedKey(identity: newMac.id, key: peer.key))))
    }
}
