import Foundation
import Network

/// The Bonjour service of TelaExtra and the TCP settings shared by both sides.
public enum TransportPolicy {
    public static let serviceType = "_telaextra._tcp"
    /// TXT record key that tells a probe listener from the Phase 1 receiver.
    public static let roleKey = "role"
    public static let probeRole = "probe"
    /// The receiver app (#9).
    public static let receiverRole = "receiver"
    /// Port of the probe listener when none is given.
    public static let defaultProbePort: UInt16 = 47_811
    /// Port of the receiver app; another one is picked if it is taken (Bonjour announces whichever).
    public static let defaultReceiverPort: UInt16 = 47_813

    /// Hosts the tests may connect to.
    public static let loopbackHosts: Set<String> = ["127.0.0.1", "::1", "localhost"]

    /// TCP without Nagle (each message leaves at once), with keepalive to notice a dead peer.
    /// Peer-to-peer (AWDL) stays off: the traffic goes through the home Wi-Fi or the cable.
    public static func parameters(loopbackOnly: Bool) -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 2
        tcp.keepaliveInterval = 1
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.includePeerToPeer = false
        if loopbackOnly {
            parameters.requiredInterfaceType = .loopback
        }
        return parameters
    }

    /// Inside the tests only loopback hosts are allowed.
    public static func checkHost(_ host: String) throws {
        if TestEnvironment.isTesting && !loopbackHosts.contains(host.lowercased()) {
            throw TestEnvironmentError.realResourceInTests("a rede da casa (\(host))")
        }
    }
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
