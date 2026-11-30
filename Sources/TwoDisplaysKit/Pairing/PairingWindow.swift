import Foundation

/// When the receiver takes a new pairing (#10): only after the owner pressed P on the iMac, for
/// two minutes, one attempt at a time, at most three attempts, and one pairing.
///
/// The code protects the MacBook (it is talking to the iMac in front of the owner), but any device
/// on the network could compute it too. The window keeps such a device from pairing with the iMac
/// at any other time.
public final class PairingWindow: @unchecked Sendable {
    public static let duration = 120.0
    public static let maxAttempts = 3

    public static let closedReason = "o pareamento não está aberto no iMac: aperte P na tela do 2Displays Receptor"
    public static let busyReason = "outro MacBook está pareando com o iMac agora"
    public static let attemptsReason = "tentativas demais: abra o pareamento de novo no iMac (tecla P)"

    private let now: @Sendable () -> Double
    private let lock = NSLock()
    private var deadline: Double?
    private var attempts = 0
    private var inProgress = false

    /// - Parameter now: seconds of a monotonic clock (the tests pass their own).
    public init(now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    /// Opens (or reopens) the window, with the attempts back to zero.
    public func open(duration: Double = PairingWindow.duration) {
        lock.withLock {
            deadline = now() + duration
            attempts = 0
        }
    }

    public func close() {
        lock.withLock { deadline = nil }
    }

    public var isOpen: Bool {
        lock.withLock { openLocked }
    }

    /// Open, with attempts left: whether the pairing listener should stay up.
    public var canTryAgain: Bool {
        lock.withLock { openLocked && attempts < Self.maxAttempts }
    }

    public var secondsLeft: Double {
        lock.withLock { deadline.map { max(0, $0 - now()) } ?? 0 }
    }

    /// Starts an attempt: nil when it may go on, otherwise why not (sent to the sender).
    public func begin() -> String? {
        lock.withLock {
            guard openLocked else { return Self.closedReason }
            guard !inProgress else { return Self.busyReason }
            guard attempts < Self.maxAttempts else { return Self.attemptsReason }
            attempts += 1
            inProgress = true
            return nil
        }
    }

    /// Ends the attempt that `begin()` allowed. A pairing closes the window.
    public func finish(success: Bool) {
        lock.withLock {
            inProgress = false
            if success { deadline = nil }
        }
    }

    private var openLocked: Bool {
        guard let deadline else { return false }
        return now() < deadline
    }
}
