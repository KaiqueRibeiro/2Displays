import CryptoKit
import Foundation

public enum PairingError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The other side said no.
    case refused(String)
    /// The owner typed a code that is not this side's.
    case codeMismatch
    /// The sender's revealed key is not the one it promised: someone in the middle.
    case commitmentMismatch
    /// The other side did not derive the same key.
    case proofMismatch
    case unexpected(String)
    case timeout(String)
    case connection(String)
    case store(String)

    public var description: String {
        switch self {
        case .refused(let reason): "o outro lado recusou: \(reason)"
        case .codeMismatch: "o código digitado não confere com o do iMac"
        case .commitmentMismatch: "a chave revelada não é a prometida: pode haver alguém no meio"
        case .proofMismatch: "o outro lado não chegou à mesma chave: pode haver alguém no meio"
        case .unexpected(let detail): "passo fora de ordem: \(detail)"
        case .timeout(let what): "sem resposta: \(what)"
        case .connection(let detail): "a conexão caiu: \(detail)"
        case .store(let detail): "não foi possível guardar o pareamento: \(detail)"
        }
    }
}

/// Who a Mac is in the pairing: its identifier (not a secret) and the name shown to the owner.
public struct PairingIdentity: Equatable, Sendable {
    public var id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = PairingMessage.trimmed(name)
    }
}

/// The MacBook's side. `start()` goes up to the code (now on the iMac's screen); `confirm(code:)`
/// takes what the owner typed and, if it matches, finishes and keeps the key.
public final class PairingInitiator: @unchecked Sendable {
    /// Who answered: the receiver to pair with.
    public struct Challenge: Equatable, Sendable {
        public var receiver: PairingIdentity
    }

    private let channel: PairingChannel
    private let me: PairingIdentity
    private let store: PairingStore
    private let timeout: Double
    private let lock = NSLock()
    private var pending: (secrets: PairingCrypto.Secrets, receiver: PairingIdentity)?

    public init(connection: MessageConnection, identity: PairingIdentity, store: PairingStore, timeout: Double = 30) {
        channel = PairingChannel(connection: connection)
        me = identity
        self.store = store
        self.timeout = timeout
    }

    public func start() async throws -> Challenge {
        channel.start()
        try await channel.waitReady(timeout: timeout)
        let privateKey = P256.KeyAgreement.PrivateKey()
        let publicKey = privateKey.publicKey.x963Representation
        let nonce = PairingCrypto.nonce()
        let commitment = PairingCrypto.commitment(publicKey: publicKey, nonce: nonce)
        channel.send(.commit(deviceID: me.id, deviceName: me.name, commitment: commitment))

        let reply = try await channel.next(timeout: timeout)
        if reply.step == .refused { throw finish(.refused(reply.reason ?? "?")) }
        guard reply.step == .key, let receiverID = reply.deviceID, let receiverName = reply.deviceName,
              let receiverKey = reply.publicKey, let receiverNonce = reply.nonce
        else { throw finish(.unexpected("esperava a chave do iMac, veio \(reply.step.rawValue)")) }
        guard let receiverPublic = try? P256.KeyAgreement.PublicKey(x963Representation: receiverKey) else {
            throw finish(.unexpected("chave pública do iMac inválida"))
        }
        channel.send(.reveal(publicKey: publicKey, nonce: nonce))

        let shared = try privateKey.sharedSecretFromKeyAgreement(with: receiverPublic)
        let transcript = PairingCrypto.Transcript(
            senderID: me.id, senderName: me.name, commitment: commitment,
            receiverID: receiverID, receiverName: receiverName, receiverKey: receiverKey, receiverNonce: receiverNonce,
            senderKey: publicKey, senderNonce: nonce
        )
        let receiver = PairingIdentity(id: receiverID, name: receiverName)
        lock.withLock { pending = (PairingCrypto.derive(shared: shared, transcript: transcript), receiver) }
        return Challenge(receiver: receiver)
    }

    /// The code the owner read on the iMac. Wrong: the iMac is told and nothing is kept.
    public func confirm(code typed: String) async throws -> PairedPeer {
        guard let (secrets, receiver) = lock.withLock({ pending }) else {
            throw finish(.unexpected("o código veio antes da troca de chaves"))
        }
        guard PairingCrypto.codesMatch(typed: typed, expected: secrets.pairingCode) else {
            channel.sendAndClose(.refused("o código digitado no MacBook não confere"))
            throw PairingError.codeMismatch
        }
        channel.send(.confirm(proof: PairingCrypto.proof(pairKey: secrets.pairKey, transcriptHash: secrets.transcriptHash, step: .confirm)))

        let reply = try await channel.next(timeout: timeout)
        if reply.step == .refused { throw finish(.refused(reply.reason ?? "?")) }
        let expected = PairingCrypto.proof(pairKey: secrets.pairKey, transcriptHash: secrets.transcriptHash, step: .done)
        guard reply.step == .done, let proof = reply.proof, PairingCrypto.constantTimeEqual(proof, expected) else {
            throw finish(.proofMismatch)
        }
        let peer = PairedPeer(id: receiver.id, name: receiver.name, key: secrets.pairKey)
        do {
            try store.save(peer)
        } catch {
            throw finish(.store(String(describing: error)))
        }
        channel.close()
        return peer
    }

    public func cancel() {
        channel.close()
    }

    private func finish(_ error: PairingError) -> PairingError {
        channel.close()
        return error
    }
}

/// The iMac's side, one per connection on the pairing listener.
public final class PairingResponder: @unchecked Sendable {
    public enum Outcome: Sendable {
        case paired(PairedPeer)
        /// The attempt counted (a sender began) and failed.
        case failed(PairingError)
        /// Nothing began: a stray connection (Happy Eyeballs) or garbage before the first step.
        case ignored(PairingError)
    }

    private let channel: PairingChannel
    private let me: PairingIdentity
    private let window: PairingWindow
    private let store: PairingStore
    private let confirmTimeout: Double
    private let stepTimeout: Double
    private let onCode: @Sendable (_ pairingCode: String, _ sender: PairingIdentity) -> Void
    private let beforeDone: @Sendable (PairedPeer) async -> Void

    /// - Parameters:
    ///   - confirmTimeout: how long the owner has to type the code on the MacBook.
    ///   - onCode: the code to show on the iMac's screen, and who asked.
    ///   - beforeDone: runs once the key is kept and before the MacBook hears the pairing is done
    ///     (the receiver restarts its video listener with the new key here, so the MacBook can
    ///     connect at once).
    public init(
        connection: MessageConnection, identity: PairingIdentity, window: PairingWindow, store: PairingStore,
        confirmTimeout: Double = PairingWindow.duration, stepTimeout: Double = 15,
        beforeDone: @escaping @Sendable (PairedPeer) async -> Void = { _ in },
        onCode: @escaping @Sendable (_ pairingCode: String, _ sender: PairingIdentity) -> Void
    ) {
        channel = PairingChannel(connection: connection)
        me = identity
        self.window = window
        self.store = store
        self.confirmTimeout = confirmTimeout
        self.stepTimeout = stepTimeout
        self.beforeDone = beforeDone
        self.onCode = onCode
    }

    public func run() async -> Outcome {
        channel.start()
        let commit: PairingMessage
        do {
            try await channel.waitReady(timeout: stepTimeout)
            commit = try await channel.next(timeout: stepTimeout)
        } catch {
            channel.close()
            return .ignored(error as? PairingError ?? .connection(String(describing: error)))
        }
        guard commit.step == .commit, let senderID = commit.deviceID, let senderName = commit.deviceName,
              let commitment = commit.commitment
        else {
            channel.sendAndClose(.refused("passo fora de ordem"))
            return .ignored(.unexpected("esperava o compromisso, veio \(commit.step.rawValue)"))
        }
        if let reason = window.begin() {
            channel.sendAndClose(.refused(reason))
            return .ignored(.refused(reason))
        }
        let outcome = await exchange(sender: PairingIdentity(id: senderID, name: senderName), commitment: commitment)
        if case .paired = outcome {
            window.finish(success: true)
        } else {
            window.finish(success: false)
        }
        return outcome
    }

    private func exchange(sender: PairingIdentity, commitment: Data) async -> Outcome {
        do {
            let privateKey = P256.KeyAgreement.PrivateKey()
            let publicKey = privateKey.publicKey.x963Representation
            let nonce = PairingCrypto.nonce()
            channel.send(.key(deviceID: me.id, deviceName: me.name, publicKey: publicKey, nonce: nonce))

            let reveal = try await channel.next(timeout: stepTimeout)
            guard reveal.step == .reveal, let senderKey = reveal.publicKey, let senderNonce = reveal.nonce else {
                return refuse(.unexpected("esperava a revelação, veio \(reveal.step.rawValue)"))
            }
            guard PairingCrypto.constantTimeEqual(PairingCrypto.commitment(publicKey: senderKey, nonce: senderNonce), commitment) else {
                return refuse(.commitmentMismatch)
            }
            guard let senderPublic = try? P256.KeyAgreement.PublicKey(x963Representation: senderKey) else {
                return refuse(.unexpected("chave pública do MacBook inválida"))
            }
            let shared = try privateKey.sharedSecretFromKeyAgreement(with: senderPublic)
            let secrets = PairingCrypto.derive(shared: shared, transcript: PairingCrypto.Transcript(
                senderID: sender.id, senderName: sender.name, commitment: commitment,
                receiverID: me.id, receiverName: me.name, receiverKey: publicKey, receiverNonce: nonce,
                senderKey: senderKey, senderNonce: senderNonce
            ))
            onCode(secrets.pairingCode, sender)

            let confirm = try await channel.next(timeout: confirmTimeout)
            if confirm.step == .refused {
                channel.close()
                return .failed(.refused(confirm.reason ?? "?"))
            }
            let expected = PairingCrypto.proof(pairKey: secrets.pairKey, transcriptHash: secrets.transcriptHash, step: .confirm)
            guard confirm.step == .confirm, let proof = confirm.proof, PairingCrypto.constantTimeEqual(proof, expected) else {
                return refuse(.proofMismatch)
            }
            let peer = PairedPeer(id: sender.id, name: sender.name, key: secrets.pairKey)
            do {
                try store.save(peer)
            } catch {
                return refuse(.store(String(describing: error)))
            }
            await beforeDone(peer)
            channel.sendAndClose(.done(proof: PairingCrypto.proof(pairKey: secrets.pairKey, transcriptHash: secrets.transcriptHash, step: .done)))
            return .paired(peer)
        } catch {
            channel.close()
            return .failed(error as? PairingError ?? .connection(String(describing: error)))
        }
    }

    private func refuse(_ error: PairingError) -> Outcome {
        channel.sendAndClose(.refused(error.description))
        return .failed(error)
    }
}

/// The pairing messages of one connection, awaited one at a time with a timeout.
final class PairingChannel: @unchecked Sendable {
    private let connection: MessageConnection
    private let lock = NSLock()
    private let timerQueue = DispatchQueue(label: "local.2displays.pairing")
    private var inbox: [PairingMessage] = []
    private var failure: PairingError?
    private var isReady = false
    private var readyWaiter: CheckedContinuation<Void, Error>?
    private var messageWaiter: (id: Int, continuation: CheckedContinuation<PairingMessage, Error>)?
    private var nextWaitID = 0

    /// More than this many unread messages is not a pairing.
    static let maxInbox = 4

    init(connection: MessageConnection) {
        self.connection = connection
    }

    func start() {
        connection.start { [self] event in handle(event) }
    }

    func send(_ message: PairingMessage) {
        connection.send(.pairing(message))
    }

    /// Sends and closes once it left (a refusal, the last step).
    func sendAndClose(_ message: PairingMessage) {
        let connection = self.connection
        connection.send(.pairing(message)) { _ in connection.cancel() }
    }

    func close() {
        connection.cancel()
    }

    func waitReady(timeout: Double) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let now = lock.withLock { () -> Result<Void, PairingError>? in
                if let failure { return .failure(failure) }
                if isReady { return .success(()) }
                readyWaiter = continuation
                return nil
            }
            if let now { return continuation.resume(with: now) }
            timerQueue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let waiter = self?.lock.withLock({ () -> CheckedContinuation<Void, Error>? in
                    defer { self?.readyWaiter = nil }
                    return self?.readyWaiter
                }) else { return }
                waiter.resume(throwing: PairingError.timeout("a conexão em \(Int(timeout)) s"))
            }
        }
    }

    func next(timeout: Double) async throws -> PairingMessage {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<PairingMessage, Error>) in
            let (now, id) = lock.withLock { () -> (Result<PairingMessage, PairingError>?, Int) in
                if !inbox.isEmpty { return (.success(inbox.removeFirst()), 0) }
                if let failure { return (.failure(failure), 0) }
                nextWaitID += 1
                messageWaiter = (nextWaitID, continuation)
                return (nil, nextWaitID)
            }
            if let now { return continuation.resume(with: now) }
            timerQueue.asyncAfter(deadline: .now() + timeout) { [weak self] in
                guard let waiter = self?.lock.withLock({ () -> CheckedContinuation<PairingMessage, Error>? in
                    guard let current = self?.messageWaiter, current.id == id else { return nil }
                    self?.messageWaiter = nil
                    return current.continuation
                }) else { return }
                waiter.resume(throwing: PairingError.timeout("o passo seguinte do pareamento em \(Int(timeout)) s"))
            }
        }
    }

    private func handle(_ event: ConnectionEvent) {
        switch event {
        case .ready:
            let waiter = lock.withLock { () -> CheckedContinuation<Void, Error>? in
                isReady = true
                defer { readyWaiter = nil }
                return readyWaiter
            }
            waiter?.resume()
        case .message(.pairing(let message), _):
            let (waiter, overflow) = lock.withLock { () -> (CheckedContinuation<PairingMessage, Error>?, Bool) in
                if let waiter = messageWaiter {
                    messageWaiter = nil
                    return (waiter.continuation, false)
                }
                inbox.append(message)
                return (nil, inbox.count > Self.maxInbox)
            }
            waiter?.resume(returning: message)
            if overflow { fail(.unexpected("mensagens demais"), cancel: true) }
        case .message(let other, _):
            fail(.unexpected("mensagem \(other.type) no pareamento"), cancel: true)
        case .closed(let error):
            fail(.connection(error?.description ?? "fechada"), cancel: false)
        }
    }

    private func fail(_ error: PairingError, cancel: Bool) {
        let (ready, message) = lock.withLock { () -> (CheckedContinuation<Void, Error>?, CheckedContinuation<PairingMessage, Error>?) in
            if failure == nil { failure = error }
            defer {
                readyWaiter = nil
                messageWaiter = nil
            }
            return (readyWaiter, messageWaiter?.continuation)
        }
        ready?.resume(throwing: error)
        message?.resume(throwing: error)
        if cancel { connection.cancel() }
    }
}
