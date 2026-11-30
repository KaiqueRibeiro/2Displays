import CryptoKit
import Foundation
import Testing
@testable import TwoDisplaysKit

/// Fictitious, fixed private keys: the same exchange every run.
enum PairingSamples {
    static let senderPrivate = try! P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x11, count: 32))
    static let receiverPrivate = try! P256.KeyAgreement.PrivateKey(rawRepresentation: Data(repeating: 0x22, count: 32))
    static let senderNonce = Data(repeating: 0x33, count: 32)
    static let receiverNonce = Data(repeating: 0x44, count: 32)

    static var transcript: PairingCrypto.Transcript {
        let senderKey = senderPrivate.publicKey.x963Representation
        return PairingCrypto.Transcript(
            senderID: "MacBook-ficticio", senderName: "MacBook fictício",
            commitment: PairingCrypto.commitment(publicKey: senderKey, nonce: senderNonce),
            receiverID: "iMac-ficticio", receiverName: "iMac fictício",
            receiverKey: receiverPrivate.publicKey.x963Representation, receiverNonce: receiverNonce,
            senderKey: senderKey, senderNonce: senderNonce
        )
    }

    static func senderSecrets(_ transcript: PairingCrypto.Transcript = transcript) throws -> PairingCrypto.Secrets {
        let shared = try senderPrivate.sharedSecretFromKeyAgreement(with: receiverPrivate.publicKey)
        return PairingCrypto.derive(shared: shared, transcript: transcript)
    }
}

@Suite("Pairing cryptography")
struct PairingCryptoTests {
    @Test("The code always has six digits, zeros included")
    func sixDigits() throws {
        #expect(PairingCrypto.code(from: 4_217) == "004217")
        #expect(PairingCrypto.code(from: 999_999) == "999999")
        #expect(PairingCrypto.code(from: 1_000_000) == "000000")
        #expect(PairingCrypto.code(from: UInt64.max).count == 6)
        let code = try PairingSamples.senderSecrets().pairingCode
        #expect(code.count == 6 && code.allSatisfy(\.isNumber))
        #expect(PairingCrypto.displayed("004217") == "004 217")
    }

    @Test("Both sides reach the same code and key; the same exchange always gives the same ones")
    func bothSides() throws {
        let sender = try PairingSamples.senderSecrets()
        let shared = try PairingSamples.receiverPrivate.sharedSecretFromKeyAgreement(with: PairingSamples.senderPrivate.publicKey)
        let receiver = PairingCrypto.derive(shared: shared, transcript: PairingSamples.transcript)
        #expect(sender.pairingCode == receiver.pairingCode)
        #expect(sender.pairKey == receiver.pairKey)
        #expect(sender.pairKey.count == PairingCrypto.keySize)
        #expect(try PairingSamples.senderSecrets().pairingCode == sender.pairingCode)
    }

    @Test("Any change in what was said changes the code and the key", arguments: 0..<9)
    func boundToTranscript(_ field: Int) throws {
        var changed = PairingSamples.transcript
        let other = Data(repeating: 0x55, count: 32)
        switch field {
        case 0: changed.senderID += "x"
        case 1: changed.senderName += "x"
        case 2: changed.commitment = other
        case 3: changed.receiverID += "x"
        case 4: changed.receiverName += "x"
        case 5: changed.receiverKey = PairingSamples.senderPrivate.publicKey.x963Representation
        case 6: changed.receiverNonce = other
        case 7: changed.senderKey = PairingSamples.receiverPrivate.publicKey.x963Representation
        default: changed.senderNonce = other
        }
        let original = try PairingSamples.senderSecrets()
        let modified = try PairingSamples.senderSecrets(changed)
        #expect(modified.pairingCode != original.pairingCode)
        #expect(modified.pairKey != original.pairKey)
    }

    @Test("The key never comes from the code: same code space, unrelated keys")
    func keyIsNotTheCode() throws {
        let secrets = try PairingSamples.senderSecrets()
        #expect(!secrets.pairKey.isEmpty)
        #expect(secrets.pairKey != Data(secrets.pairingCode.utf8))
        #expect(secrets.pairKey != Data(SHA256.hash(data: Data(secrets.pairingCode.utf8))))
    }

    @Test("The commitment binds the public key and the nonce")
    func commitment() {
        let key = PairingSamples.senderPrivate.publicKey.x963Representation
        let otherKey = PairingSamples.receiverPrivate.publicKey.x963Representation
        let base = PairingCrypto.commitment(publicKey: key, nonce: PairingSamples.senderNonce)
        #expect(base.count == PairingCrypto.digestSize)
        #expect(base == PairingCrypto.commitment(publicKey: key, nonce: PairingSamples.senderNonce))
        #expect(base != PairingCrypto.commitment(publicKey: otherKey, nonce: PairingSamples.senderNonce))
        #expect(base != PairingCrypto.commitment(publicKey: key, nonce: PairingSamples.receiverNonce))
    }

    @Test("Each step has its own proof, and only the same key gives it")
    func proofs() throws {
        let secrets = try PairingSamples.senderSecrets()
        let confirm = PairingCrypto.proof(pairKey: secrets.pairKey, transcriptHash: secrets.transcriptHash, step: .confirm)
        let done = PairingCrypto.proof(pairKey: secrets.pairKey, transcriptHash: secrets.transcriptHash, step: .done)
        let otherKey = PairingCrypto.proof(pairKey: PairingCrypto.nonce(), transcriptHash: secrets.transcriptHash, step: .confirm)
        #expect(confirm.count == PairingCrypto.digestSize)
        #expect(confirm != done)
        #expect(confirm != otherKey)
    }

    @Test("The typed code: spaces and dashes are fine, anything else is not")
    func typedCode() {
        #expect(PairingCrypto.codesMatch(typed: "123456", expected: "123456"))
        #expect(PairingCrypto.codesMatch(typed: "123 456", expected: "123456"))
        #expect(PairingCrypto.codesMatch(typed: " 123-456 ", expected: "123456"))
        for wrong in ["654321", "12345", "1234567", "12a456", "", "１２３４５６"] {
            #expect(!PairingCrypto.codesMatch(typed: wrong, expected: "123456"), "\(wrong)")
        }
    }

    @Test("The MacBook's field takes the iMac's form, 000 000, as the owner types")
    func mask() {
        let cases: [(String, String)] = [
            ("", ""), ("1", "1"), ("123", "123"), ("1234", "123 4"), ("123456", "123 456"),
            ("1234567", "123 456"), ("123 ", "123"), ("123 4", "123 4"), ("12a3 4-5", "123 45"),
            ("123-456", "123 456"), ("１２３", ""),
        ]
        for (typed, shown) in cases {
            #expect(PairingCrypto.maskedCode(typed) == shown, "“\(typed)”")
        }
        #expect(PairingCrypto.maskedCode(PairingCrypto.maskedCode("123456")) == "123 456")
        #expect(PairingCrypto.isWholeCode("123 456"))
        #expect(!PairingCrypto.isWholeCode("123 45"))
        #expect(PairingCrypto.codesMatch(typed: PairingCrypto.maskedCode("042917"), expected: "042917"))
    }

    @Test("Descriptions never show a code or a key")
    func redacted() throws {
        let secrets = try PairingSamples.senderSecrets()
        let peer = PairedPeer(id: "iMac-ficticio", name: "iMac fictício", key: secrets.pairKey)
        let psk = PreSharedKey(identity: "MacBook-ficticio", key: secrets.pairKey)
        for text in ["\(secrets)", String(reflecting: secrets), "\(peer)", String(reflecting: peer), "\(psk)", String(reflecting: psk)] {
            #expect(!text.contains(secrets.pairingCode), "\(text)")
            #expect(!text.contains(secrets.pairKey.base64EncodedString()), "\(text)")
            #expect(!text.contains(secrets.pairKey.map { String(format: "%02x", $0) }.joined()), "\(text)")
        }
    }
}

@Suite("The pairing store is read once per launch")
struct CachingPairingStoreTests {
    /// Counts the reads, like each Keychain read that could make macOS ask.
    final class CountingStore: PairingStore, @unchecked Sendable {
        private let lock = NSLock()
        private var peer: PairedPeer?
        private var failNext = false
        private(set) var idReads = 0
        private(set) var peerReads = 0
        private(set) var writes = 0

        init(peer: PairedPeer? = nil) { self.peer = peer }

        func failOnce() { lock.withLock { failNext = true } }
        func deviceID() throws -> String { lock.withLock { idReads += 1; return "MacBook-ficticio" } }
        func pairedPeer() throws -> PairedPeer? {
            try lock.withLock {
                peerReads += 1
                if failNext {
                    failNext = false
                    throw PairingStoreError.keychain(operation: "a leitura", status: -25293)
                }
                return peer
            }
        }
        func save(_ peer: PairedPeer) throws { lock.withLock { writes += 1; self.peer = peer } }
    }

    static let peer = PairedPeer(id: "iMac-ficticio", name: "iMac fictício", key: Data(repeating: 7, count: 32))

    @Test("Many refreshes of the window, one read underneath; no pairing is remembered too")
    func readsOnce() throws {
        for kept in [Self.peer, nil] as [PairedPeer?] {
            let base = CountingStore(peer: kept)
            let store = CachingPairingStore(base)
            for _ in 0..<20 {
                #expect(try store.pairedPeer() == kept)
                #expect(try store.deviceID() == "MacBook-ficticio")
            }
            #expect(base.peerReads == 1)
            #expect(base.idReads == 1)
        }
    }

    @Test("A new pairing goes through and is answered without reading again")
    func savesThrough() throws {
        let base = CountingStore()
        let store = CachingPairingStore(base)
        #expect(try store.pairedPeer() == nil)
        try store.save(Self.peer)
        #expect(try store.pairedPeer() == Self.peer)
        #expect(base.writes == 1)
        #expect(base.peerReads == 1)
    }

    @Test("A failed read is not kept: the next call tries again")
    func errorsNotKept() throws {
        let base = CountingStore(peer: Self.peer)
        base.failOnce()
        let store = CachingPairingStore(base)
        #expect(throws: PairingStoreError.self) { try store.pairedPeer() }
        #expect(try store.pairedPeer() == Self.peer)
        #expect(base.peerReads == 2)
    }
}

@Suite("Pairing window on the iMac")
struct PairingWindowTests {
    final class Clock: @unchecked Sendable {
        var now = 1_000.0
    }

    @Test("Closed until the owner opens it; then one attempt at a time")
    func openAndBusy() {
        let clock = Clock()
        let window = PairingWindow(now: { clock.now })
        #expect(!window.isOpen)
        #expect(window.begin() == PairingWindow.closedReason)
        window.open()
        #expect(window.isOpen)
        #expect(window.begin() == nil)
        #expect(window.begin() == PairingWindow.busyReason)
        window.finish(success: false)
        #expect(window.isOpen)
        #expect(window.begin() == nil)
    }

    @Test("Three attempts at most, then it refuses until opened again")
    func attempts() {
        let window = PairingWindow(now: { 0 })
        window.open()
        for _ in 0..<PairingWindow.maxAttempts {
            #expect(window.begin() == nil)
            window.finish(success: false)
        }
        #expect(!window.canTryAgain)
        #expect(window.begin() == PairingWindow.attemptsReason)
        window.open()
        #expect(window.begin() == nil)
    }

    @Test("It closes by itself after two minutes, and after a pairing")
    func closes() {
        let clock = Clock()
        let window = PairingWindow(now: { clock.now })
        window.open()
        clock.now += PairingWindow.duration - 1
        #expect(window.isOpen)
        clock.now += 2
        #expect(!window.isOpen)
        #expect(window.begin() == PairingWindow.closedReason)

        window.open()
        #expect(window.begin() == nil)
        window.finish(success: true)
        #expect(!window.isOpen)
    }
}

@Suite("Pairing messages")
struct PairingMessageTests {
    static let digest = Data(repeating: 1, count: PairingCrypto.digestSize)
    static let publicKey = PairingSamples.senderPrivate.publicKey.x963Representation
    static let nonce = Data(repeating: 2, count: PairingCrypto.nonceSize)

    static var validMessages: [PairingMessage] {
        [
            .commit(deviceID: "MacBook-ficticio", deviceName: "MacBook fictício", commitment: digest),
            .key(deviceID: "iMac-ficticio", deviceName: "iMac fictício", publicKey: publicKey, nonce: nonce),
            .reveal(publicKey: publicKey, nonce: nonce),
            .confirm(proof: digest),
            .done(proof: digest),
            .refused("o pareamento não está aberto"),
        ]
    }

    @Test("Each step with exactly its fields passes and survives the wire", arguments: validMessages)
    func valid(_ message: PairingMessage) throws {
        try message.validate()
        let frame = try Frame.decode(try Message.pairing(message).encoded())
        #expect(try Message(frame: frame) == .pairing(message))
    }

    @Test("A long name is cut to 64 characters; an empty one becomes “Mac”")
    func names() throws {
        let long = PairingMessage.commit(deviceID: "a", deviceName: String(repeating: "x", count: 200), commitment: Self.digest)
        #expect(long.deviceName?.count == PairingMessage.maxNameLength)
        try long.validate()
        #expect(PairingIdentity(id: "a", name: "  ").name == "Mac")
    }
}
