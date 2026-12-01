import Foundation
import Network

public enum ConnectionEvent: Sendable {
    case ready(PathInfo)
    /// `arrivedAt` is the `MonotonicClock` time when the last byte of the message was read.
    case message(Message, arrivedAt: UInt64)
    /// nil: this side called `cancel()`. A close by the peer, clean or by reset, is `.peerClosed`.
    case closed(ConnectionError?)
}

public enum ConnectionError: Error, Equatable, Sendable, CustomStringConvertible {
    case network(String)
    case protocolViolation(ProtocolError)
    case peerClosed
    case timeout(String)

    public var description: String {
        switch self {
        case .network(let detail): "erro de rede: \(detail)"
        case .protocolViolation(let error): "o outro lado violou o protocolo: \(error)"
        case .peerClosed: "o outro lado fechou a conexão"
        case .timeout(let what): "sem resposta: \(what)"
        }
    }

    /// How a network error ends an open connection. A reset by the peer is the peer closing: a Mac
    /// that closes with messages of the other side still unread (frame acks, pongs and reports
    /// never stop) sends a reset instead of a clean close, and quitting the app does the same.
    /// A broken pipe is the same close seen by a write instead of a read: this side was still
    /// sending (an ack, a report) when the peer's close arrived. A link that fails gives a timeout
    /// or an unreachable network instead.
    public static func closing(_ error: NWError) -> ConnectionError {
        if case .posix(let code) = error, code == .ECONNRESET || code == .EPIPE { return .peerClosed }
        return .network(String(describing: error))
    }
}

/// A TCP connection that sends and receives `Message`s.
///
/// Events are delivered in order on the connection's own serial queue. After `closed`, nothing
/// else is delivered.
public final class MessageConnection: @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let log = Log.logger("transport")

    // Touched only on `queue`.
    private var decoder = FrameDecoder()
    private var handler: (@Sendable (ConnectionEvent) -> Void)?
    private var finished = false
    /// Holds the connection while it is open, even if the caller keeps no reference.
    private var keepAlive: MessageConnection?

    // Read from any thread.
    private let lock = NSLock()
    private var queuedBytes = 0
    private var currentPath: PathInfo?

    init(connection: NWConnection, label: String) {
        self.connection = connection
        queue = DispatchQueue(label: "local.2displays.connection.\(label)", qos: .userInteractive)
    }

    /// Connects to a host and port. Inside the tests, only to loopback.
    public static func connect(host: String, port: UInt16, security: TransportSecurity = .plain, route: NetworkRoute = .any) throws -> MessageConnection {
        try TransportPolicy.checkHost(host)
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw ConnectionError.network("porta inválida \(port)")
        }
        let loopback = TransportPolicy.loopbackHosts.contains(host.lowercased())
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: TransportPolicy.parameters(loopbackOnly: loopback, security: security, route: route))
        return MessageConnection(connection: connection, label: "\(host):\(port)")
    }

    /// Connects to an endpoint found by `ServiceBrowser` (never used inside the tests).
    /// - Parameters:
    ///   - route: `.cable` keeps the connection off the Wi-Fi (#25).
    ///   - interface: the interface to resolve and connect through (the cable it was found on).
    public static func connect(to endpoint: NWEndpoint, security: TransportSecurity = .plain, route: NetworkRoute = .any, interface: NWInterface? = nil) throws -> MessageConnection {
        try TestEnvironment.refuseInTests("o Bonjour da rede da casa")
        let parameters = TransportPolicy.parameters(loopbackOnly: false, security: security, route: route)
        if let interface { parameters.requiredInterface = interface }
        let connection = NWConnection(to: endpoint, using: parameters)
        return MessageConnection(connection: connection, label: "bonjour")
    }

    /// For the listener: wraps an accepted connection.
    static func accepted(_ connection: NWConnection) -> MessageConnection {
        MessageConnection(connection: connection, label: "accepted")
    }

    public var path: PathInfo? { lock.withLock { currentPath } }

    /// The TLS version and cipher suite negotiated (0x0303 and 0xCCAC with the pairing key), or nil
    /// for plain TCP or before the handshake.
    public var negotiatedTLS: (version: UInt16, cipherSuite: UInt16)? {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return nil }
        let protocolMetadata = metadata.securityProtocolMetadata
        return (
            sec_protocol_metadata_get_negotiated_tls_protocol_version(protocolMetadata).rawValue,
            sec_protocol_metadata_get_negotiated_tls_ciphersuite(protocolMetadata).rawValue
        )
    }

    /// Bytes handed to `send` whose sending has not completed yet.
    public var bytesInFlight: Int { lock.withLock { queuedBytes } }

    public var remoteDescription: String {
        String(describing: connection.currentPath?.remoteEndpoint ?? connection.endpoint)
    }

    public func start(_ handler: @escaping @Sendable (ConnectionEvent) -> Void) {
        queue.async { [self] in
            self.handler = handler
            keepAlive = finished ? nil : self
            connection.stateUpdateHandler = { [weak self] state in self?.handle(state) }
            connection.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                let info = PathInfo(path: path)
                lock.withLock { currentPath = info }
            }
            connection.start(queue: queue)
        }
    }

    /// Queues a message. `completion` runs when the bytes were handed to the network stack.
    public func send(_ message: Message, completion: (@Sendable (ConnectionError?) -> Void)? = nil) {
        let data: Data
        do {
            data = try message.encoded()
        } catch {
            completion?(.protocolViolation(error as? ProtocolError ?? .truncated))
            return
        }
        sendRaw(data, completion: completion)
    }

    /// Already encoded bytes (several messages in a row, or a prepared probe message).
    public func sendRaw(_ data: Data, completion: (@Sendable (ConnectionError?) -> Void)? = nil) {
        let size = data.count
        lock.withLock { queuedBytes += size }
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            if let self { lock.withLock { queuedBytes -= size } }
            completion?(error.map { .network(String(describing: $0)) })
        })
    }

    /// Sends and waits until the stack took the bytes.
    public func sendAndWait(_ message: Message) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            send(message) { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    /// Closes the connection. The handler receives `closed(nil)` if it was still open.
    public func cancel() {
        queue.async { [self] in
            connection.cancel()
            finish(nil)
        }
    }

    // MARK: - On the queue

    private func handle(_ state: NWConnection.State) {
        switch state {
        case .ready:
            let info = PathInfo(path: connection.currentPath)
            lock.withLock { currentPath = info }
            handler?(.ready(info))
            receive()
        case .failed(let error):
            finish(.closing(error))
        case .waiting(let error):
            // No route yet (Wi-Fi off, peer not listening): give up instead of waiting forever.
            connection.cancel()
            finish(.network(String(describing: error)))
        case .cancelled:
            finish(nil)
        default:
            break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self, !finished else { return }
            if let data, !data.isEmpty {
                let arrivedAt = MonotonicClock.now()
                decoder.append(data)
                do {
                    while let frame = try decoder.next() {
                        let message = try Message(frame: frame)
                        handler?(.message(message, arrivedAt: arrivedAt))
                        if finished { return }
                    }
                } catch {
                    log.error("Protocolo violado: \(String(describing: error), privacy: .public)")
                    connection.cancel()
                    finish(.protocolViolation(error as? ProtocolError ?? .truncated))
                    return
                }
            }
            if let error {
                // A reset may cut a message in half: that is the peer leaving, not a truncation.
                finish(.closing(error))
                connection.cancel()
                return
            }
            if isComplete {
                // A clean close in the middle of a message is still a truncation.
                let truncated = (try? decoder.finish()) == nil
                connection.cancel()
                finish(truncated ? .protocolViolation(.truncated) : .peerClosed)
                return
            }
            receive()
        }
    }

    private func finish(_ error: ConnectionError?) {
        guard !finished else { return }
        finished = true
        handler?(.closed(error))
        handler = nil
        keepAlive = nil
    }
}
