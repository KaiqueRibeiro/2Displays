import CryptoKit
import Foundation
import SyntheticFrames
import Testing
import TestSupport
import TwoDisplaysKit
import TwoDisplaysReceiverCore

/// The pairing's defences (#10), with real connections on loopback and stores in memory.
@Suite("Pairing refuses what it should", .serialized)
struct PairingSecurityTests {
    /// The iMac's side on a loopback listener: what it showed and how each attempt ended.
    final class ResponderHost: @unchecked Sendable {
        let window = PairingWindow()
        let store = MemoryPairingStore(deviceID: "iMac-ficticio")
        let identity: PairingIdentity
        private let lock = NSLock()
        private var shownCodes: [String] = []
        private var results: [PairingResponder.Outcome] = []

        init(name: String = "iMac fictício", id: String = "iMac-ficticio") {
            identity = PairingIdentity(id: id, name: name)
        }

        func start() async throws -> LoopbackPair {
            try await LoopbackPair.start { connection in
                let responder = PairingResponder(connection: connection, identity: self.identity, window: self.window, store: self.store, confirmTimeout: 10, stepTimeout: 5) { code, _ in
                    self.lock.withLock { self.shownCodes.append(code) }
                }
                Task {
                    let outcome = await responder.run()
                    self.lock.withLock { self.results.append(outcome) }
                }
            }
        }

        var codes: [String] { lock.withLock { shownCodes } }
        var outcomes: [PairingResponder.Outcome] { lock.withLock { results } }
    }

    static let macBook = PairingIdentity(id: "MacBook-ficticio", name: "MacBook fictício")

    func eventually(timeout: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// Any code but `code`.
    func other(than code: String) -> String {
        code == "000000" ? "000001" : "000000"
    }

    @Test("A wrong code is refused on the MacBook, the iMac is told, and neither side keeps a key")
    func wrongCode() async throws {
        let host = ResponderHost()
        host.window.open()
        let pair = try await host.start()
        defer { pair.stop() }
        let senderStore = MemoryPairingStore(deviceID: Self.macBook.id)
        let initiator = PairingInitiator(connection: try pair.connect(), identity: Self.macBook, store: senderStore)

        let challenge = try await initiator.start()
        #expect(challenge.receiver == host.identity)
        #expect(await eventually { host.codes.count == 1 })
        await #expect(throws: PairingError.codeMismatch) {
            _ = try await initiator.confirm(code: other(than: host.codes[0]))
        }
        #expect(await eventually { host.outcomes.count == 1 })
        guard case .failed(.refused) = host.outcomes.first else {
            Issue.record("o iMac não soube da recusa: \(String(describing: host.outcomes.first))")
            return
        }
        #expect(try senderStore.pairedPeer() == nil)
        #expect(try host.store.pairedPeer() == nil)
        #expect(host.window.canTryAgain, "um código errado não fecha a janela")
    }

    @Test("Someone in the middle: each side shows a different code, and the MacBook refuses the iMac's")
    func manInTheMiddle() async throws {
        // The real iMac.
        let iMac = ResponderHost()
        iMac.window.open()
        let iMacPair = try await iMac.start()
        defer { iMacPair.stop() }
        // The attacker answers the MacBook passing itself off as the iMac, and pairs with the iMac as a MacBook.
        let attacker = ResponderHost(name: iMac.identity.name, id: iMac.identity.id)
        attacker.window.open()
        let attackerPair = try await attacker.start()
        defer { attackerPair.stop() }

        let senderStore = MemoryPairingStore(deviceID: Self.macBook.id)
        let sender = PairingInitiator(connection: try attackerPair.connect(), identity: Self.macBook, store: senderStore)
        let toIMac = PairingInitiator(connection: try iMacPair.connect(), identity: Self.macBook, store: MemoryPairingStore())
        _ = try await sender.start()
        _ = try await toIMac.start()
        #expect(await eventually { attacker.codes.count == 1 && iMac.codes.count == 1 })

        // The owner types the code on the iMac's screen into the MacBook.
        #expect(attacker.codes[0] != iMac.codes[0], "códigos iguais: 1 chance em 1 milhão")
        await #expect(throws: PairingError.codeMismatch) {
            _ = try await sender.confirm(code: iMac.codes[0])
        }
        #expect(try senderStore.pairedPeer() == nil)
        toIMac.cancel()
    }

    @Test("A revealed key that is not the promised one is refused, and nothing is kept")
    func brokenCommitment() async throws {
        let host = ResponderHost()
        host.window.open()
        let pair = try await host.start()
        defer { pair.stop() }
        let connection = try pair.connect()
        let events = EventCollector()
        connection.start { events.record($0) }
        #expect(await events.wait { $0.isReady })

        let promised = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        let nonce = PairingCrypto.nonce()
        connection.send(.pairing(.commit(deviceID: Self.macBook.id, deviceName: Self.macBook.name, commitment: PairingCrypto.commitment(publicKey: promised, nonce: nonce))))
        #expect(await events.wait { $0.messages.contains { if case .pairing(let message) = $0 { message.step == .key } else { false } } })
        let swapped = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        connection.send(.pairing(.reveal(publicKey: swapped, nonce: nonce)))

        #expect(await eventually { host.outcomes.count == 1 })
        guard case .failed(.commitmentMismatch) = host.outcomes.first else {
            Issue.record("resultado: \(String(describing: host.outcomes.first))")
            return
        }
        #expect(await events.wait { $0.messages.contains { if case .pairing(let message) = $0 { message.step == .refused } else { false } } })
        #expect(host.codes.isEmpty, "nenhum código com a chave trocada")
        #expect(try host.store.pairedPeer() == nil)
        connection.cancel()
    }

    @Test("With the window closed, the iMac refuses before sending any key")
    func windowClosed() async throws {
        let host = ResponderHost()
        let pair = try await host.start()
        defer { pair.stop() }
        let initiator = PairingInitiator(connection: try pair.connect(), identity: Self.macBook, store: MemoryPairingStore())
        await #expect(throws: PairingError.refused(PairingWindow.closedReason)) {
            _ = try await initiator.start()
        }
        #expect(host.codes.isEmpty)
    }

    @Test("After three wrong codes, the window refuses until opened again on the iMac")
    func tooManyAttempts() async throws {
        let host = ResponderHost()
        host.window.open()
        let pair = try await host.start()
        defer { pair.stop() }
        for attempt in 1...PairingWindow.maxAttempts {
            let initiator = PairingInitiator(connection: try pair.connect(), identity: Self.macBook, store: MemoryPairingStore())
            _ = try await initiator.start()
            #expect(await eventually { host.codes.count == attempt })
            _ = try? await initiator.confirm(code: other(than: host.codes[attempt - 1]))
            #expect(await eventually { host.outcomes.count == attempt })
        }
        let last = PairingInitiator(connection: try pair.connect(), identity: Self.macBook, store: MemoryPairingStore())
        await #expect(throws: PairingError.refused(PairingWindow.attemptsReason)) {
            _ = try await last.start()
        }
    }

    @Test("A MacBook without the pairing key never gets a session, encrypted or not")
    func unpairedRefused() async throws {
        let pairing = PairingFixture()
        let started = Counter()
        let service = ReceiverService(store: pairing.receiver, callbacks: .init(
            started: { _, _, _ in started.add() },
            ended: { _ in }
        ))
        let port = try await service.start(listening: .init(port: 0))
        defer { service.stop() }
        let configuration = VideoSessionSender.Configuration(
            encoder: EncoderConfiguration(codec: .hevc, width: 640, height: 360, megabits: 4, lowLatency: false, input: .yuv420v),
            drop: DropPolicy(), pingInterval: 0.05, responseTimeout: 3, connectTimeout: 5, snapshotInterval: 0.2
        )
        for security in [PairingFixture.strangerSecurity, TransportSecurity.plain] {
            let connection = try MessageConnection.connect(host: "127.0.0.1", port: port, security: security)
            let sender = try VideoSessionSender(configuration: configuration, connection: connection, hello: FakeSystem.sender())
            await #expect(throws: (any Error).self) {
                _ = try await sender.start(source: SyntheticCaptureSource(width: 640, height: 360, input: .yuv420v, frames: 10))
            }
        }
        try await Task.sleep(for: .milliseconds(200))
        #expect(started.value == 0, "uma sessão começou sem a chave")
    }

    @Test("The real Keychain is refused inside the tests")
    func keychainRefused() {
        #expect(throws: TestEnvironmentError.self) { try KeychainPairingStore() }
    }

    @Test("Pairing messages out of shape are refused by the parser", arguments: Self.malformedMessages)
    func malformed(_ message: PairingMessage) throws {
        let payload = try JSONEncoder().encode(message)
        #expect(throws: ProtocolError.self) { try Message(frame: Frame(type: .pairing, payload: payload)) }
    }

    static var malformedMessages: [PairingMessage] {
        let digest = Data(repeating: 1, count: 32)
        let key = P256.KeyAgreement.PrivateKey().publicKey.x963Representation
        let nonce = Data(repeating: 2, count: 32)
        return [
            PairingMessage(step: .commit, deviceID: "MacBook", deviceName: "MacBook"),
            PairingMessage(step: .commit, deviceID: "MacBook", deviceName: "MacBook", commitment: digest, publicKey: key),
            PairingMessage(step: .commit, deviceID: "Mac/../Book", deviceName: "MacBook", commitment: digest),
            PairingMessage(step: .commit, deviceID: "MacBook", deviceName: String(repeating: "x", count: 65), commitment: digest),
            PairingMessage(step: .commit, deviceID: "MacBook", deviceName: "", commitment: digest),
            PairingMessage(step: .key, deviceID: "iMac", deviceName: "iMac", publicKey: key.prefix(64), nonce: nonce),
            PairingMessage(step: .key, deviceID: "iMac", deviceName: "iMac", publicKey: key, nonce: nonce.prefix(16)),
            PairingMessage(step: .reveal, deviceID: "MacBook", publicKey: key, nonce: nonce),
            PairingMessage(step: .confirm, proof: digest.prefix(31)),
            PairingMessage(step: .done, proof: digest, reason: "a mais"),
            PairingMessage(step: .refused, reason: ""),
            PairingMessage(step: .refused, reason: String(repeating: "x", count: 201)),
        ]
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func add() { lock.withLock { count += 1 } }
        var value: Int { lock.withLock { count } }
    }
}
