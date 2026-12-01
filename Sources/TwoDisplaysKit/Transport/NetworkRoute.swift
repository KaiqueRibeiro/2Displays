import Foundation
import Network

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
    /// The routes to try, in order.
    public static func routes(cableInterfaces: [String]) -> [NetworkRoute] {
        cableInterfaces.isEmpty ? [.any] : [.cable, .any]
    }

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

    /// The cable interfaces up right now, by name ("en7", "bridge0").
    public static func current(timeout: Double = 1) async -> [String] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[String], Never>) in
            let monitor = NWPathMonitor()
            let once = OnceFlag()
            let queue = DispatchQueue(label: "local.2displays.cable")
            monitor.pathUpdateHandler = { path in
                guard once.claim() else { return }
                monitor.cancel()
                let names = path.availableInterfaces.filter { isCable(type: $0.type, name: $0.name) }.map(\.name)
                continuation.resume(returning: names)
            }
            monitor.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) {
                guard once.claim() else { return }
                monitor.cancel()
                continuation.resume(returning: [])
            }
        }
    }
}

private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.withLock {
            defer { done = true }
            return !done
        }
    }
}
