import Foundation
import TwoDisplaysKit

/// A real `MessageListener` on 127.0.0.1 and connections to it, for the end-to-end tests.
/// Inside the tests the listener only accepts loopback and never announces itself.
public final class LoopbackPair: @unchecked Sendable {
    public let listener: MessageListener
    public let port: UInt16

    private init(listener: MessageListener, port: UInt16) {
        self.listener = listener
        self.port = port
    }

    /// Starts a listener whose accepted connections go to `onConnection` (not started yet).
    public static func start(onConnection: @escaping @Sendable (MessageConnection) -> Void) async throws -> LoopbackPair {
        let listener = try MessageListener(options: .init(port: 0, advertise: false, loopbackOnly: true))
        let port = try await listener.start(onConnection: onConnection)
        return LoopbackPair(listener: listener, port: port)
    }

    /// A listener that answers like `net-listen` (`ProbeResponder`).
    public static func responder(system: SystemState? = FakeSystem.quiet) async throws -> LoopbackPair {
        try await start { connection in
            let responder = ProbeResponder(connection: connection) {
                Hello(role: .listener, probeVersion: "teste", osVersion: "macOS fictício", architecture: "x86_64", system: system)
            }
            ResponderRegistry.shared.keep(responder)
            responder.run { _ in ResponderRegistry.shared.release(responder) }
        }
    }

    /// A listener that answers like `decode --listen` (`StreamReceiver`).
    public static func streamReceiver(options: StreamReceiver.Options, onDecoded: (@Sendable (VideoFrame, DecodedFrame) -> Void)? = nil) async throws -> LoopbackPair {
        try await start { connection in
            let receiver = StreamReceiver(connection: connection, options: options, hello: {
                Hello(role: .listener, probeVersion: "teste", osVersion: "macOS fictício", architecture: "x86_64", system: FakeSystem.quiet)
            }, onDecoded: onDecoded)
            ResponderRegistry.shared.keep(receiver)
            receiver.run { _ in ResponderRegistry.shared.release(receiver) }
        }
    }

    /// A listener that runs the receiver app's session (`VideoSessionReceiver`). `onDecoded` also
    /// gets the receiver, to report the frames it "displayed".
    public static func videoReceiver(
        options: VideoSessionReceiver.Options = .init(),
        admit: @escaping @Sendable (Hello) -> String? = { _ in nil },
        onAccept: @escaping @Sendable (VideoSessionReceiver) -> Void = { _ in },
        onOverlay: @escaping @Sendable (Bool) -> Void = { _ in },
        onTiles: @escaping @Sendable (DecodedTiles) -> Void = { _ in },
        onVerify: @escaping @Sendable (VerifyRequest, @escaping @Sendable (VerifyResult) -> Void) -> Void = { _, _ in },
        onDecoded: @escaping @Sendable (DecodedVideo, VideoSessionReceiver) -> Void = { _, _ in },
        onEnd: @escaping @Sendable (VideoSessionReceiver.Summary) -> Void = { _ in }
    ) async throws -> LoopbackPair {
        try await start { connection in
            let box = WeakReceiver()
            let receiver = VideoSessionReceiver(
                connection: connection, options: options,
                hello: { Hello(role: .listener, probeVersion: "teste", osVersion: "macOS fictício", architecture: "x86_64", system: nil) },
                admit: admit,
                onOverlay: onOverlay,
                onTiles: onTiles,
                onVerify: onVerify,
                onDecoded: { decoded in
                    if let receiver = box.receiver { onDecoded(decoded, receiver) }
                }
            )
            box.receiver = receiver
            onAccept(receiver)
            ResponderRegistry.shared.keep(receiver)
            receiver.run { summary in
                ResponderRegistry.shared.release(receiver)
                onEnd(summary)
            }
        }
    }

    public func connect(port: UInt16? = nil) throws -> MessageConnection {
        try MessageConnection.connect(host: "127.0.0.1", port: port ?? self.port)
    }

    public func stop() {
        listener.cancel()
    }
}

/// Fictitious system states for the hello messages.
public enum FakeSystem {
    public static let quiet = SystemState(awdl0: .init(up: true, status: "inactive"), universalControlRunning: false)
    public static let busy = SystemState(awdl0: .init(up: true, status: "active"), universalControlRunning: true)

    public static func sender() -> Hello {
        Hello(role: .sender, probeVersion: "teste", osVersion: "macOS fictício", architecture: "arm64", system: quiet)
    }
}

final class WeakReceiver: @unchecked Sendable {
    weak var receiver: VideoSessionReceiver?
}

/// Keeps responders and receivers alive while their connection is open.
final class ResponderRegistry: @unchecked Sendable {
    static let shared = ResponderRegistry()
    private let lock = NSLock()
    private var objects: [ObjectIdentifier: AnyObject] = [:]

    func keep(_ object: AnyObject) {
        lock.withLock { objects[ObjectIdentifier(object)] = object }
    }

    func release(_ object: AnyObject) {
        lock.withLock { objects[ObjectIdentifier(object)] = nil }
    }
}

/// Collects the events of a connection and lets a test wait for them.
public final class EventCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [ConnectionEvent] = []

    public init() {}

    public func record(_ event: ConnectionEvent) {
        lock.withLock { events.append(event) }
    }

    public var messages: [Message] {
        lock.withLock {
            events.compactMap { if case .message(let message, _) = $0 { message } else { nil } }
        }
    }

    public var closedError: ConnectionError?? {
        lock.withLock {
            for event in events { if case .closed(let error) = event { return .some(error) } }
            return nil
        }
    }

    public var isReady: Bool {
        lock.withLock { events.contains { if case .ready = $0 { true } else { false } } }
    }

    /// Polls until `condition` holds or `timeout` passes; returns whether it held.
    @discardableResult
    public func wait(timeout: Double = 5, _ condition: @escaping (EventCollector) -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition(self) { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition(self)
    }
}
