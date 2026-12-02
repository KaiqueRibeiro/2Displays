import Foundation
import Network

/// The Bonjour service of 2Displays and the TCP settings shared by both sides.
public enum TransportPolicy {
    public static let serviceType = "_2displays._tcp"
    /// TXT record key that tells a probe listener from the Phase 1 receiver.
    public static let roleKey = "role"
    public static let probeRole = "probe"
    /// The receiver app (#9): video, only over TLS with the pairing key (#10).
    public static let receiverRole = "receiver"
    /// The receiver's pairing listener, announced only while the owner opened the window on the iMac (#10).
    public static let pairingRole = "pairing"
    /// TXT record key with the receiver's device identifier (not a secret), to match the pairing
    /// listener with the receiver and the receiver with the stored key.
    public static let deviceKey = "id"
    /// Port of the probe listener when none is given.
    public static let defaultProbePort: UInt16 = 47_811
    /// Port of the receiver app; another one is picked if it is taken (Bonjour announces whichever).
    public static let defaultReceiverPort: UInt16 = 47_813

    /// Hosts the tests may connect to.
    public static let loopbackHosts: Set<String> = ["127.0.0.1", "::1", "localhost"]

    /// TLS 1.2 `ECDHE_PSK_WITH_CHACHA20_POLY1305_SHA256` (0xCCAC). Network.framework does not take a
    /// pre-shared key over TLS 1.3 (the handshake fails, #10); this suite adds an ephemeral ECDHE to
    /// the key, so a key that leaks later does not open recorded sessions.
    public static let pskCipherSuite: UInt16 = 0xCCAC

    /// TCP without Nagle (each message leaves at once), with keepalive to notice a dead peer.
    /// Peer-to-peer (AWDL) stays off: the traffic goes through the home Wi-Fi or the cable.
    /// With `route: .cable` (#25), Wi-Fi and cellular are not allowed: only a wired interface
    /// (Ethernet, a USB-C adapter, the Thunderbolt bridge) can carry the connection.
    public static func parameters(loopbackOnly: Bool, security: TransportSecurity = .plain, route: NetworkRoute = .any) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: tlsOptions(security), tcp: tcp)
        parameters.includePeerToPeer = false
        if route == .cable {
            parameters.prohibitedInterfaceTypes = [.wifi, .cellular]
        }
        if loopbackOnly {
            parameters.requiredInterfaceType = .loopback
        }
        return parameters
    }

    /// nil for plain TCP; otherwise TLS 1.2 with the pre-shared key and the one suite above.
    static func tlsOptions(_ security: TransportSecurity) -> NWProtocolTLS.Options? {
        guard case .preSharedKey(let psk) = security else { return nil }
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        let key = psk.key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(psk.identity.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, key as __DispatchData, identity as __DispatchData)
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        if let suite = tls_ciphersuite_t(rawValue: pskCipherSuite) {
            sec_protocol_options_append_tls_ciphersuite(options, suite)
        }
        return tls
    }

    /// Inside the tests only loopback hosts are allowed.
    public static func checkHost(_ host: String) throws {
        if TestEnvironment.isTesting && !loopbackHosts.contains(host.lowercased()) {
            throw TestEnvironmentError.realResourceInTests("a rede da casa (\(host))")
        }
    }
}

/// How a connection is protected.
public enum TransportSecurity: Sendable {
    /// Plain TCP: the probes, and the pairing itself (its own key exchange protects it).
    case plain
    /// TLS with the key both Macs derived when they paired (#10). Without the same key on the
    /// other side, the handshake fails and nothing of the session is ever read.
    case preSharedKey(PreSharedKey)

    public var isEncrypted: Bool {
        if case .preSharedKey = self { return true }
        return false
    }
}

/// A pairing key and the name it goes by in the TLS handshake (the sender's device identifier).
/// Its description never shows the key.
public struct PreSharedKey: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public var identity: String
    public var key: Data

    public init(identity: String, key: Data) {
        self.identity = identity
        self.key = key
    }

    public var description: String { "PreSharedKey(\(identity), \(key.count) bytes)" }
    public var debugDescription: String { description }
}

/// The interface a connection is using.
public struct PathInfo: Codable, Equatable, Sendable {
    /// "en0", "bridge0", "lo0"...
    public var interfaceName: String?
    /// "wifi", "wiredEthernet", "loopback", "other" or "cellular".
    public var interfaceType: String?

    public init(interfaceName: String?, interfaceType: String?) {
        self.interfaceName = interfaceName
        self.interfaceType = interfaceType
    }

    public init(path: NWPath?) {
        let interface = path?.availableInterfaces.first
        self.init(interfaceName: interface?.name, interfaceType: interface.map { Self.name(of: $0.type) })
    }

    /// In Portuguese, for the reports: "Wi-Fi (en0)", "cabo (bridge0)".
    public var label: String {
        let name = interfaceName.map { " (\($0))" } ?? ""
        switch interfaceType {
        case "wifi": return "Wi-Fi" + name
        case "wiredEthernet": return "cabo" + name
        // The Thunderbolt bridge (#25).
        case "other" where interfaceName?.hasPrefix("bridge") == true: return "cabo Thunderbolt" + name
        case "loopback": return "loopback" + name
        case .some(let other): return other + name
        case .none: return "desconhecida"
        }
    }

    static func name(of type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: "wifi"
        case .wiredEthernet: "wiredEthernet"
        case .loopback: "loopback"
        case .cellular: "cellular"
        case .other: "other"
        @unknown default: "other"
        }
    }
}
