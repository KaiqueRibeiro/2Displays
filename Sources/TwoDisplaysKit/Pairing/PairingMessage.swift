import Foundation

/// One step of the pairing (#10), as JSON on the wire (the binary fields as base64).
///
///     MacBook → iMac   commit   its identifier, its name and H(its public key ‖ its nonce)
///     iMac → MacBook   key      its identifier, its name, its public key and nonce
///     MacBook → iMac   reveal   its public key and nonce (the iMac checks them against the commit)
///                      both derive the 6-digit code; the iMac shows it; the owner types it on the MacBook
///     MacBook → iMac   confirm  proof of the derived key (sent only when the typed code matched)
///     iMac → MacBook   done     the iMac's proof; both keep the key
///     either side      refused  why, in Portuguese, for the other side's window
///
/// The commit comes before the iMac's key, so whoever sits in the middle cannot pick keys until
/// the codes match: each try has one chance in a million.
public struct PairingMessage: Codable, Equatable, Sendable {
    public enum Step: String, Codable, Sendable {
        case commit, key, reveal, confirm, done, refused
    }

    public static let maxNameLength = 64
    public static let maxIDLength = 64
    public static let maxReasonLength = 200

    public var step: Step
    public var deviceID: String?
    public var deviceName: String?
    public var commitment: Data?
    public var publicKey: Data?
    public var nonce: Data?
    public var proof: Data?
    public var reason: String?

    public init(step: Step, deviceID: String? = nil, deviceName: String? = nil, commitment: Data? = nil, publicKey: Data? = nil, nonce: Data? = nil, proof: Data? = nil, reason: String? = nil) {
        self.step = step
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.commitment = commitment
        self.publicKey = publicKey
        self.nonce = nonce
        self.proof = proof
        self.reason = reason
    }

    public static func commit(deviceID: String, deviceName: String, commitment: Data) -> PairingMessage {
        PairingMessage(step: .commit, deviceID: deviceID, deviceName: Self.trimmed(deviceName), commitment: commitment)
    }

    public static func key(deviceID: String, deviceName: String, publicKey: Data, nonce: Data) -> PairingMessage {
        PairingMessage(step: .key, deviceID: deviceID, deviceName: Self.trimmed(deviceName), publicKey: publicKey, nonce: nonce)
    }

    public static func reveal(publicKey: Data, nonce: Data) -> PairingMessage {
        PairingMessage(step: .reveal, publicKey: publicKey, nonce: nonce)
    }

    public static func confirm(proof: Data) -> PairingMessage {
        PairingMessage(step: .confirm, proof: proof)
    }

    public static func done(proof: Data) -> PairingMessage {
        PairingMessage(step: .done, proof: proof)
    }

    public static func refused(_ reason: String) -> PairingMessage {
        PairingMessage(step: .refused, reason: String(reason.prefix(maxReasonLength)))
    }

    /// Exactly the fields of its step, each in its size: anything else is refused before use.
    public func validate() throws {
        func require(_ condition: Bool, _ detail: String) throws {
            guard condition else { throw ProtocolError.malformedPayload(.pairing, detail) }
        }
        let identity = deviceID != nil || deviceName != nil
        switch step {
        case .commit:
            try requireIdentity()
            try require(commitment?.count == PairingCrypto.digestSize, "compromisso com tamanho errado")
            try require(publicKey == nil && nonce == nil && proof == nil && reason == nil, "campos a mais no compromisso")
        case .key:
            try requireIdentity()
            try require(publicKey?.count == PairingCrypto.publicKeySize, "chave pública com tamanho errado")
            try require(nonce?.count == PairingCrypto.nonceSize, "nonce com tamanho errado")
            try require(commitment == nil && proof == nil && reason == nil, "campos a mais na chave")
        case .reveal:
            try require(!identity, "identificação a mais na revelação")
            try require(publicKey?.count == PairingCrypto.publicKeySize, "chave pública com tamanho errado")
            try require(nonce?.count == PairingCrypto.nonceSize, "nonce com tamanho errado")
            try require(commitment == nil && proof == nil && reason == nil, "campos a mais na revelação")
        case .confirm, .done:
            try require(!identity, "identificação a mais na prova")
            try require(proof?.count == PairingCrypto.digestSize, "prova com tamanho errado")
            try require(commitment == nil && publicKey == nil && nonce == nil && reason == nil, "campos a mais na prova")
        case .refused:
            try require(!identity, "identificação a mais na recusa")
            try require((1...Self.maxReasonLength).contains(reason?.count ?? 0), "motivo vazio ou longo demais")
            try require(commitment == nil && publicKey == nil && nonce == nil && proof == nil, "campos a mais na recusa")
        }
    }

    private func requireIdentity() throws {
        guard let deviceID, (1...Self.maxIDLength).contains(deviceID.count),
              deviceID.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") })
        else { throw ProtocolError.malformedPayload(.pairing, "identificador inválido") }
        guard let deviceName, (1...Self.maxNameLength).contains(deviceName.count) else {
            throw ProtocolError.malformedPayload(.pairing, "nome vazio ou longo demais")
        }
    }

    static func trimmed(_ name: String) -> String {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return String((clean.isEmpty ? "Mac" : clean).prefix(maxNameLength))
    }
}
