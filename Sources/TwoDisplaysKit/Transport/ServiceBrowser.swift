import Foundation
import Network

/// Keeps the list of 2Displays listeners of one role on Bonjour, for the sender's window: the
/// owner picks a receiver by name (`ReceiverSelection`). Never inside the tests.
public final class ServiceWatcher: @unchecked Sendable {
    private let browser: NWBrowser
    private let role: String
    private let queue = DispatchQueue(label: "local.2displays.watcher")

    public init(role: String) throws {
        try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        browser = NWBrowser(for: .bonjourWithTXTRecord(type: TransportPolicy.serviceType, domain: nil), using: parameters)
        self.role = role
    }

    /// `onChange` gets the whole list, sorted by name, each time it changes (on the watcher's queue).
    public func start(onChange: @escaping @Sendable ([ServiceBrowser.Found]) -> Void) {
        let role = self.role
        browser.browseResultsChangedHandler = { results, _ in
            onChange(ServiceBrowser.found(in: results, role: role))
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
    }

    static func found(in results: Set<NWBrowser.Result>, role: String) -> [Found] {
        results.compactMap { result -> Found? in
            guard case .bonjour(let txt) = result.metadata, txt[TransportPolicy.roleKey] == role else { return nil }
            var name = String(describing: result.endpoint)
            if case .service(let serviceName, _, _, _) = result.endpoint { name = serviceName }
            return Found(endpoint: result.endpoint, name: name)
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

    public static func find(role: String = TransportPolicy.probeRole, timeout seconds: Double = 10) async throws -> Found {
        try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
        let parameters = NWParameters()
        parameters.includePeerToPeer = false
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: TransportPolicy.serviceType, domain: nil), using: parameters)
        let queue = DispatchQueue(label: "local.2displays.browser")
        let resumed = ResumeOnce()

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Found, Error>) in
            browser.browseResultsChangedHandler = { results, _ in
                for result in results {
                    guard case .bonjour(let txt) = result.metadata, txt[TransportPolicy.roleKey] == role else { continue }
                    var name = String(describing: result.endpoint)
                    if case .service(let serviceName, _, _, _) = result.endpoint { name = serviceName }
                    if resumed.claim() {
                        browser.cancel()
                        continuation.resume(returning: Found(endpoint: result.endpoint, name: name))
                    }
                    return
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
