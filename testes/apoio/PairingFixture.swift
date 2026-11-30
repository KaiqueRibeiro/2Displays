import Foundation
import TwoDisplaysKit

/// Two fictitious Macs already paired with a random key made for the test (never a real key, never
/// the Keychain).
public struct PairingFixture: Sendable {
    public let sender: MemoryPairingStore
    public let receiver: MemoryPairingStore
    public let senderID: String
    public let receiverID: String
    public let key: Data

    public init() {
        senderID = "MacBook-ficticio-\(UUID().uuidString.prefix(8))"
        receiverID = "iMac-ficticio-\(UUID().uuidString.prefix(8))"
        key = PairingCrypto.nonce()
        sender = MemoryPairingStore(deviceID: senderID, peer: PairedPeer(id: receiverID, name: "iMac fictício", key: key))
        receiver = MemoryPairingStore(deviceID: receiverID, peer: PairedPeer(id: senderID, name: "MacBook fictício", key: key))
    }

    /// How the paired sender connects: its identifier and the shared key.
    public var senderSecurity: TransportSecurity {
        .preSharedKey(PreSharedKey(identity: senderID, key: key))
    }

    /// A device that never paired: a key of its own.
    public static var strangerSecurity: TransportSecurity {
        .preSharedKey(PreSharedKey(identity: "estranho", key: PairingCrypto.nonce()))
    }
}
