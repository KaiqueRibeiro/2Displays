import Foundation
import Network

/// Listens for TCP connections and, outside the tests, announces itself on Bonjour.
public final class MessageListener: @unchecked Sendable {
    public struct Options: Sendable {
        /// 0 picks a free port.
        public var port: UInt16
        /// Announce `_2displays._tcp` on Bonjour, with the TXT record `role`.
        public var advertise: Bool
        public var serviceName: String?
        public var role: String
        /// Accept only 127.0.0.1/::1. Always true inside the tests.
        public var loopbackOnly: Bool
        /// Plain TCP, or TLS with the pairing key (#10).
        public var security: TransportSecurity
        /// More TXT entries besides `role` (the receiver's device identifier, for example).
        public var txt: [String: String]

        public init(port: UInt16 = 0, advertise: Bool = false, serviceName: String? = nil, role: String = TransportPolicy.probeRole, loopbackOnly: Bool = false, security: TransportSecurity = .plain, txt: [String: String] = [:]) {
            self.port = port
            self.advertise = advertise
            self.serviceName = serviceName
            self.role = role
            self.loopbackOnly = loopbackOnly
            self.security = security
            self.txt = txt
        }
    }

    public enum ListenerError: Error, CustomStringConvertible {
        case invalidPort(UInt16)
        case failed(String)

        public var description: String {
            switch self {
            case .invalidPort(let port): "porta inválida: \(port)"
            case .failed(let detail): "não foi possível escutar: \(detail)"
            }
        }
    }

    public let options: Options
    private let listener: NWListener
    private let queue = DispatchQueue(label: "local.2displays.listener", qos: .userInteractive)
    private let log = Log.logger("transport")

    /// Inside the tests, Bonjour is refused and only loopback is accepted.
    public init(options: Options) throws {
        var options = options
        if options.advertise {
            try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
        }
        if TestEnvironment.isTesting {
            options.loopbackOnly = true
        }
        self.options = options

        let parameters = TransportPolicy.parameters(loopbackOnly: options.loopbackOnly, security: options.security)
        // The receiver restarts its listener on the same port after a pairing (#10).
        parameters.allowLocalEndpointReuse = true
        let port: NWEndpoint.Port
        if options.port == 0 {
            port = .any
        } else if let value = NWEndpoint.Port(rawValue: options.port) {
            port = value
        } else {
            throw ListenerError.invalidPort(options.port)
        }
        do {
            listener = try NWListener(using: parameters, on: port)
        } catch {
            throw ListenerError.failed(String(describing: error))
        }
        if options.advertise {
            var txt = NWTXTRecord()
            for (key, value) in options.txt { txt[key] = value }
            txt[TransportPolicy.roleKey] = options.role
            listener.service = NWListener.Service(name: options.serviceName, type: TransportPolicy.serviceType, txtRecord: txt)
        }
    }

    /// Whether the listener's parameters restrict it to loopback (checked by the security tests).
    public var acceptsOnlyLoopback: Bool {
        listener.parameters.requiredInterfaceType == .loopback
    }

    /// Starts listening and returns the port. Each accepted connection is handed over not started.
    public func start(onConnection: @escaping @Sendable (MessageConnection) -> Void) async throws -> UInt16 {
        let resumed = ResumeOnce()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UInt16, Error>) in
            listener.newConnectionHandler = { connection in
                onConnection(MessageConnection.accepted(connection))
            }
            listener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    let port = self?.listener.port?.rawValue ?? 0
                    if resumed.claim() { continuation.resume(returning: port) }
                case .failed(let error):
                    self?.log.error("Listener falhou: \(String(describing: error), privacy: .public)")
                    if resumed.claim() { continuation.resume(throwing: ListenerError.failed(String(describing: error))) }
                case .waiting(let error):
                    if resumed.claim() { continuation.resume(throwing: ListenerError.failed(String(describing: error))) }
                case .cancelled:
                    if resumed.claim() { continuation.resume(throwing: ListenerError.failed("cancelado")) }
                default:
                    break
                }
            }
            listener.start(queue: queue)
        }
    }

    public func cancel() {
        listener.cancel()
    }
}

/// Makes sure a continuation is resumed only once.
final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.withLock {
            if done { return false }
            done = true
            return true
        }
    }
}
