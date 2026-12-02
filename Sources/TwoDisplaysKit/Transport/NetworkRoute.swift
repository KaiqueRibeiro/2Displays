import Foundation
import Network
import SystemConfiguration

/// The way a connection may reach the other Mac (#25).
public enum NetworkRoute: String, Codable, Sendable, CaseIterable {
    /// Whatever the system picks (the home Wi-Fi, or a cable).
    case any
    /// Only a cable: Wi-Fi and cellular are not allowed.
    case cable

    /// "pelo cabo", "por qualquer caminho": for the windows and the probe.
    public var label: String {
        switch self {
        case .any: "por qualquer caminho"
        case .cable: "só pelo cabo"
        }
    }
}

/// When the cable is plugged, the sessions go through it; when it is not, or the iMac does not
/// answer through it, through the Wi-Fi as before. Nothing depends on the cable (#25).
public enum RoutePlan {
    /// The routes to try, in order: the cable first when the iMac was found through it.
    public static func routes(foundThroughCable: Bool) -> [NetworkRoute] {
        foundThroughCable ? [.cable, .any] : [.any]
    }

    /// How long to look for the iMac on Bonjour through the cable (s).
    public static let cableSearchTimeout = 2.0

    /// Whether a failure on the cable is worth trying again by any way. A refusal is the iMac's
    /// answer (busy, another version): it would say the same through the Wi-Fi.
    public static func fallsBack(after error: Error) -> Bool {
        ConnectRetry.isPassing(error)
    }

    /// How long the attempt through the cable may take before trying the Wi-Fi (s).
    public static let cableTimeout = 4.0
}

/// The wired interfaces of this Mac that are up: Ethernet (a USB-C adapter too) and the
/// Thunderbolt bridge. Read only; nothing is changed.
///
/// Read from the system's interfaces, not from the network path: the path is the way to the
/// internet, and a cable between the two Macs has no router (only a self-assigned 169.254
/// address), so it never shows there (#25, found on the owner's first try).
public enum CablePresence {
    /// Whether an interface of `type` named `name` is a cable to another Mac.
    public static func isCable(type: NWInterface.InterfaceType, name: String) -> Bool {
        switch type {
        case .wiredEthernet: true
        // The Thunderbolt bridge shows as "other"; VPNs (utun) and AWDL do not count.
        case .other: name.hasPrefix("bridge")
        default: false
        }
    }

    /// Whether a System Configuration interface type is a cable. "Bridge" is the Thunderbolt
    /// bridge (`kSCNetworkInterfaceTypeBridge`, not in the public SDK).
    public static func isWired(systemType: String) -> Bool {
        systemType == kSCNetworkInterfaceTypeEthernet as String || systemType == "Bridge"
    }

    /// The cable interfaces up right now, with an IPv4 address (a self-assigned one counts), by
    /// name ("en7", "bridge0").
    public static func active() -> [String] {
        let wired = Set(((SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? []).compactMap { interface -> String? in
            guard let name = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let type = SCNetworkInterfaceGetInterfaceType(interface) as String?,
                  isWired(systemType: type)
            else { return nil }
            return name
        })
        return activeIPv4Names().filter { wired.contains($0) }.sorted()
    }

    /// Interfaces up and running with an IPv4 address.
    static func activeIPv4Names() -> Set<String> {
        var names = Set<String>()
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return names }
        defer { freeifaddrs(first) }
        var current = first
        while let entry = current?.pointee {
            let flags = Int32(entry.ifa_flags)
            if flags & IFF_UP != 0, flags & IFF_RUNNING != 0, entry.ifa_addr?.pointee.sa_family == sa_family_t(AF_INET) {
                names.insert(String(cString: entry.ifa_name))
            }
            current = entry.ifa_next
        }
        return names
    }
}
