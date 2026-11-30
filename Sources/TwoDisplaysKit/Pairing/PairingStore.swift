import Foundation
import Security

/// The Mac this one is paired with, and the key both derived (#10).
/// Its description never shows the key.
public struct PairedPeer: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var id: String
    public var name: String
    public var key: Data

    public init(id: String, name: String, key: Data) {
        self.id = id
        self.name = name
        self.key = key
    }

    public var description: String { "PairedPeer(\(id), “\(name)”)" }
    public var debugDescription: String { description }
}

public enum PairingStoreError: Error, Equatable, Sendable, CustomStringConvertible {
    case keychain(operation: String, status: Int32)
    case corrupted(String)

    public var description: String {
        switch self {
        case .keychain(let operation, let status):
            let message = SecCopyErrorMessageString(status, nil).map { $0 as String } ?? "OSStatus \(status)"
            return "o Keychain recusou \(operation): \(message)"
        case .corrupted(let detail):
            return "o pareamento guardado está ilegível: \(detail)"
        }
    }
}

/// Where each Mac keeps its own identifier and the pairing. One pairing at a time: pairing again
/// replaces it (undoing it from the window is Phase 3).
public protocol PairingStore: AnyObject, Sendable {
    /// This Mac's identifier (not a secret), created on first use.
    func deviceID() throws -> String
    /// The Mac this one is paired with, if any.
    func pairedPeer() throws -> PairedPeer?
    /// Keeps `peer`, in place of the previous one.
    func save(_ peer: PairedPeer) throws
}

/// The store of the tests: in memory, never the real Keychain.
public final class MemoryPairingStore: PairingStore, @unchecked Sendable {
    private let lock = NSLock()
    private let id: String
    private var peer: PairedPeer?

    public init(deviceID: String = UUID().uuidString, peer: PairedPeer? = nil) {
        id = deviceID
        self.peer = peer
    }

    public func deviceID() throws -> String { id }
    public func pairedPeer() throws -> PairedPeer? { lock.withLock { peer } }
    public func save(_ peer: PairedPeer) throws { lock.withLock { self.peer = peer } }
}

/// The apps' store: the login Keychain of each Mac, never synced to iCloud.
///
/// - `local.2displays.device`: this Mac's identifier.
/// - `local.2displays.pairing`: the key, with the peer's identifier and name in the item's
///   attributes (not secret). Only the app that wrote it reads it without asking.
public final class KeychainPairingStore: PairingStore, @unchecked Sendable {
    static let deviceService = "local.2displays.device"
    static let pairingService = "local.2displays.pairing"
    static let account = "2displays"

    private struct PeerInfo: Codable {
        var id: String
        var name: String
    }

    private let lock = NSLock()

    /// Refuses inside the tests: they use `MemoryPairingStore`.
    public init() throws {
        try TestEnvironment.refuseInTests("o Keychain real")
    }

    public func deviceID() throws -> String {
        try lock.withLock {
            if let data = try read(service: Self.deviceService)?.data, let id = String(data: data, encoding: .utf8), !id.isEmpty {
                return id
            }
            let id = UUID().uuidString
            try write(service: Self.deviceService, label: "2Displays: identificador deste Mac", generic: nil, data: Data(id.utf8))
            return id
        }
    }

    public func pairedPeer() throws -> PairedPeer? {
        try lock.withLock {
            guard let item = try read(service: Self.pairingService) else { return nil }
            guard let generic = item.generic, let info = try? JSONDecoder().decode(PeerInfo.self, from: generic) else {
                throw PairingStoreError.corrupted("sem o identificador do outro Mac")
            }
            guard item.data.count == PairingCrypto.keySize else {
                throw PairingStoreError.corrupted("chave com \(item.data.count) bytes")
            }
            return PairedPeer(id: info.id, name: info.name, key: item.data)
        }
    }

    public func save(_ peer: PairedPeer) throws {
        let info = try JSONEncoder().encode(PeerInfo(id: peer.id, name: peer.name))
        try lock.withLock {
            try write(service: Self.pairingService, label: "2Displays: pareamento com \(peer.name)", generic: info, data: peer.key)
        }
    }

    // MARK: - Keychain

    private func baseQuery(service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: Self.account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    private func read(service: String) throws -> (data: Data, generic: Data?)? {
        var query = baseQuery(service: service)
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let item = result as? [String: Any], let data = item[kSecValueData as String] as? Data else {
            throw PairingStoreError.keychain(operation: "a leitura", status: status)
        }
        return (data, item[kSecAttrGeneric as String] as? Data)
    }

    private func write(service: String, label: String, generic: Data?, data: Data) throws {
        let deleted = SecItemDelete(baseQuery(service: service) as CFDictionary)
        guard deleted == errSecSuccess || deleted == errSecItemNotFound else {
            throw PairingStoreError.keychain(operation: "a troca do item", status: deleted)
        }
        var item = baseQuery(service: service)
        item[kSecAttrLabel as String] = label
        item[kSecValueData as String] = data
        if let generic { item[kSecAttrGeneric as String] = generic }
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw PairingStoreError.keychain(operation: "a gravação", status: status)
        }
    }
}
