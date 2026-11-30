import CryptoKit
import Foundation

/// The cryptography of the pairing (#10), all from CryptoKit: P-256 key agreement, SHA-256, HKDF
/// and HMAC.
///
/// - The **code** (6 digits) comes from the agreed secret and from everything both sides said, so
///   two Macs that did not talk to each other (someone in the middle) show different codes.
/// - The **key** (256 bits) comes from the same secret, never from the code: whoever only listens
///   learns nothing, and the code is no password.
public enum PairingCrypto {
    public static let nonceSize = 32
    /// P-256 public key, uncompressed (x9.63).
    public static let publicKeySize = 65
    public static let digestSize = 32
    public static let keySize = 32

    /// 32 random bytes.
    public static func nonce() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    /// H(public key ‖ nonce): the sender's promise, sent before it sees the receiver's key.
    public static func commitment(publicKey: Data, nonce: Data) -> Data {
        digest("2Displays pairing commit v1", [publicKey, nonce])
    }

    /// Everything both sides sent, in order. Changing any byte changes the code and the key.
    public struct Transcript: Equatable, Sendable {
        public var senderID: String
        public var senderName: String
        public var commitment: Data
        public var receiverID: String
        public var receiverName: String
        public var receiverKey: Data
        public var receiverNonce: Data
        public var senderKey: Data
        public var senderNonce: Data

        public init(senderID: String, senderName: String, commitment: Data, receiverID: String, receiverName: String, receiverKey: Data, receiverNonce: Data, senderKey: Data, senderNonce: Data) {
            self.senderID = senderID
            self.senderName = senderName
            self.commitment = commitment
            self.receiverID = receiverID
            self.receiverName = receiverName
            self.receiverKey = receiverKey
            self.receiverNonce = receiverNonce
            self.senderKey = senderKey
            self.senderNonce = senderNonce
        }

        public var hash: Data {
            PairingCrypto.digest("2Displays pairing transcript v1", [
                Data(senderID.utf8), Data(senderName.utf8), commitment,
                Data(receiverID.utf8), Data(receiverName.utf8), receiverKey, receiverNonce,
                senderKey, senderNonce,
            ])
        }
    }

    /// What a finished exchange yields on each side. Its description never shows the code or the key.
    public struct Secrets: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
        /// Six digits, zeros included ("004217").
        public let pairingCode: String
        public let pairKey: Data
        public let transcriptHash: Data

        public var description: String { "PairingCrypto.Secrets(…)" }
        public var debugDescription: String { description }
    }

    public static func derive(shared: SharedSecret, transcript: Transcript) -> Secrets {
        let salt = transcript.hash
        let codeBytes = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("2Displays pairing code v1".utf8), outputByteCount: 8)
        let value = codeBytes.withUnsafeBytes { bytes in bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } }
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: salt, sharedInfo: Data("2Displays pairing key v1".utf8), outputByteCount: keySize)
        return Secrets(pairingCode: code(from: value), pairKey: key.withUnsafeBytes { Data($0) }, transcriptHash: salt)
    }

    /// The six digits of a 64-bit value (the bias of the modulo is under 10⁻¹³).
    static func code(from value: UInt64) -> String {
        let number = value % 1_000_000
        let text = String(number)
        return String(repeating: "0", count: 6 - text.count) + text
    }

    /// HMAC over the transcript: shows the other side this one derived the same key.
    public static func proof(pairKey: Data, transcriptHash: Data, step: PairingMessage.Step) -> Data {
        var hmac = HMAC<SHA256>(key: SymmetricKey(data: pairKey))
        hmac.update(data: Data("2Displays pairing \(step.rawValue) v1".utf8))
        hmac.update(data: transcriptHash)
        return Data(hmac.finalize())
    }

    /// Whether the owner typed this code. Spaces and dashes are ignored ("123 456", "123-456").
    /// Compared in constant time.
    public static func codesMatch(typed: String, expected: String) -> Bool {
        let digits = typed.filter { $0 != " " && $0 != "-" }
        guard digits.count == 6, digits.allSatisfy({ $0.isASCII && $0.isNumber }) else { return false }
        return constantTimeEqual(Data(digits.utf8), Data(expected.utf8))
    }

    /// "123 456", easier to read on the iMac's screen.
    public static func displayed(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    /// What the MacBook's field shows while the owner types: the same "000 000" as the iMac. Only
    /// digits (0–9) stay, six at most, with the space after the third once a fourth comes.
    public static func maskedCode(_ typed: String) -> String {
        let digits = String(typed.filter { $0.isASCII && $0.isNumber }.prefix(6))
        guard digits.count > 3 else { return digits }
        return "\(digits.prefix(3)) \(digits.dropFirst(3))"
    }

    /// Whether the field holds a whole code: then the pairing goes on by itself.
    public static func isWholeCode(_ typed: String) -> Bool {
        typed.filter { $0.isASCII && $0.isNumber }.count == 6
    }

    public static func constantTimeEqual(_ a: Data, _ b: Data) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for (x, y) in zip(a, b) { difference |= x ^ y }
        return difference == 0
    }

    /// SHA-256 over a label and length-prefixed fields: no two field lists hash alike.
    static func digest(_ label: String, _ fields: [Data]) -> Data {
        var hash = SHA256()
        hash.update(data: Data(label.utf8))
        for field in fields {
            var length = UInt32(field.count).bigEndian
            hash.update(data: Data(bytes: &length, count: 4))
            hash.update(data: field)
        }
        return Data(hash.finalize())
    }
}
