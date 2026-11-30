import Foundation

/// Runs async work from the synchronous CLI: the work runs off the main actor while the main run
/// loop keeps turning (signals, timers). Ctrl+C cancels the work, which then has a few seconds to
/// clean up.
@MainActor
enum AsyncBridge {
    static func run<T: Sendable>(stop: StopSignal, _ operation: @escaping @Sendable () async -> T) -> T? {
        let box = ResultBox<T>()
        let task = Task.detached { box.set(await operation()) }
        stop.wait(timeout: .greatestFiniteMagnitude) { box.isSet }
        if !box.isSet {
            task.cancel()
            let deadline = Date().addingTimeInterval(10)
            while !box.isSet && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
        }
        return box.value
    }
}

final class ResultBox<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T?

    func set(_ value: T) {
        lock.withLock { stored = value }
    }

    var value: T? { lock.withLock { stored } }
    var isSet: Bool { value != nil }
}
