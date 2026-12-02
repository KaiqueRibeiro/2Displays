import Foundation
import Network

/// Keeps the list of 2Displays listeners of one role on Bonjour, for the sender's window: the
/// owner picks a receiver by name (`ReceiverSelection`). Never inside the tests.
public final class ServiceWatcher: @unchecked Sendable {
    private let browser: NWBrowser
    private let roles: Set<String>
    private let queue = DispatchQueue(label: "local.2displays.watcher")

    public init(roles: Set<String>) throws {
        try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        browser = NWBrowser(for: .bonjourWithTXTRecord(type: TransportPolicy.serviceType, domain: nil), using: parameters)
        self.roles = roles
    }

    /// `onChange` gets the whole list, sorted by name, each time it changes (on the watcher's queue).
    public func start(onChange: @escaping @Sendable ([ServiceBrowser.Found]) -> Void) {
        let roles = self.roles
        browser.browseResultsChangedHandler = { results, _ in
            onChange(ServiceBrowser.found(in: results, roles: roles))
        }
        browser.start(queue: queue)
    }

    public func cancel() {
        browser.cancel()
    }
}

/// Finds a 2Displays listener on Bonjour (never inside the tests).
public enum ServiceBrowser {
    public struct Found: Sendable {
        public var endpoint: NWEndpoint
        public var name: String
        public var role: String
        /// The receiver's device identifier, from the TXT record (the apps' receiver only).
        public var deviceID: String?
        /// The interfaces it was found on (#25: a connection through the cable must be bound to
        /// the cable's interface, or the name resolves to addresses only the Wi-Fi reaches).
        public var interfaces: [NWInterface] = []

        /// The cable interface it was found on, if any.
        public var cableInterface: NWInterface? {
            interfaces.first { CablePresence.isCable(type: $0.type, name: $0.name) }
        }
    }

    static func found(in results: Set<NWBrowser.Result>, roles: Set<String>) -> [Found] {
        results.compactMap { result -> Found? in
            guard case .bonjour(let txt) = result.metadata, let role = txt[TransportPolicy.roleKey], roles.contains(role) else { return nil }
            var name = String(describing: result.endpoint)
            if case .service(let serviceName, _, _, _) = result.endpoint { name = serviceName }
            return Found(endpoint: result.endpoint, name: name, role: role, deviceID: txt[TransportPolicy.deviceKey], interfaces: result.interfaces)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    public enum BrowserError: Error, CustomStringConvertible {
        case notFound(seconds: Double)
        case failed(String)

        public var description: String {
            switch self {
            case .notFound(let seconds): "nenhum \(TransportPolicy.serviceType) encontrado em \(Int(seconds)) s"
            case .failed(let detail): "a busca no Bonjour falhou: \(detail)"
            }
        }
    }

    /// The Bonjour search's parameters. Through the cable (#25), the search runs only on wired
    /// interfaces, so the endpoint found is bound to the cable: a service found through the Wi-Fi
    /// carries the Wi-Fi interface, and a connection to it can never leave by the cable.
    public static func parameters(route: NetworkRoute) -> NWParameters {
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        if route == .cable { parameters.prohibitedInterfaceTypes = [.wifi, .cellular] }
        return parameters
    }

    /// The first listener of `role` (and of `deviceID`, when given) found on Bonjour.
    /// - Parameter route: `.cable` searches only through the cable (#25).
    public static func find(role: String = TransportPolicy.probeRole, deviceID: String? = nil, timeout seconds: Double = 10, route: NetworkRoute = .any) async throws -> Found {
        try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: TransportPolicy.serviceType, domain: nil), using: parameters(route: route))
        let queue = DispatchQueue(label: "local.2displays.browser")
        let resumed = ResumeOnce()

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Found, Error>) in
            browser.browseResultsChangedHandler = { results, _ in
                if let first = found(in: results, roles: [role]).first(where: { deviceID == nil || $0.deviceID == deviceID }) {
                    if resumed.claim() {
                        browser.cancel()
                        continuation.resume(returning: first)
                    }
                }
            }
            browser.stateUpdateHandler = { state in
                if case .failed(let error) = state, resumed.claim() {
                    browser.cancel()
                    continuation.resume(throwing: BrowserError.failed(String(describing: error)))
                }
            }
            browser.start(queue: queue)
            queue.asyncAfter(deadline: .now() + seconds) {
                if resumed.claim() {
                    browser.cancel()
                    continuation.resume(throwing: BrowserError.notFound(seconds: seconds))
                }
            }
        }
    }
}
