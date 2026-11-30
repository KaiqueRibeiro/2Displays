import Foundation

/// The receiver shows one session at a time: the first sender that claims the slot gets the
/// screen, the others are refused with the reason until it is released.
public final class SessionSlot: @unchecked Sendable {
    public static let busyReason = "o iMac já está mostrando outra sessão"
    public static let closedReason = "o receptor está encerrando"

    private let lock = NSLock()
    private var taken = false
    private var closed = false

    public init() {}

    /// nil: this sender gets the screen; otherwise why not (the refusal sent to the sender).
    public func claim() -> String? {
        lock.withLock {
            if closed { return Self.closedReason }
            if taken { return Self.busyReason }
            taken = true
            return nil
        }
    }

    /// The session that claimed the slot ended.
    public func release() {
        lock.withLock { taken = false }
    }

    /// The receiver is closing: every later claim is refused.
    public func close() {
        lock.withLock { closed = true }
    }

    public var isTaken: Bool {
        lock.withLock { taken }
    }
}
