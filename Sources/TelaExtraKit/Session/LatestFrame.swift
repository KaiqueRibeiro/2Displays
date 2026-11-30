import Foundation

/// The newest decoded frame, waiting for the next vsync. A newer frame replaces it: the receiver
/// always shows the latest image, never a backlog of old ones.
public final class LatestFrame<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?
    private var replaced = 0

    public init() {}

    /// Keeps `value` and returns the one it replaced, which will never be shown.
    @discardableResult
    public func put(_ newValue: Value) -> Value? {
        lock.withLock {
            let old = value
            value = newValue
            if old != nil { replaced += 1 }
            return old
        }
    }

    /// The frame to show now, if a new one came since the last call.
    public func take() -> Value? {
        lock.withLock {
            defer { value = nil }
            return value
        }
    }

    /// Frames replaced before they were shown.
    public var replacedCount: Int { lock.withLock { replaced } }
}
