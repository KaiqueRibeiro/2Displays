import Foundation

/// Starting a session again after a passing failure (#10): right after a pairing, the MacBook
/// connects by itself, and the iMac's announcement on Bonjour may still point to the old listener
/// for a moment. A refusal by the receiver (busy, an offer it cannot show) is an answer, not a
/// failure: it is never tried again.
public enum ConnectRetry {
    /// Whether `error` may go away by trying again.
    public static func isPassing(_ error: Error) -> Bool {
        if let session = error as? SessionError, case .refused = session { return false }
        if error is TestEnvironmentError { return false }
        return true
    }

    /// Runs `attempt` up to `attempts` times, waiting `delay` between them, while the failure is a
    /// passing one. `attempt` gets the attempt's number, from 1, and runs on the caller's actor.
    public static func run<Value>(
        attempts: Int, delay: Duration,
        isolation: isolated (any Actor)? = #isolation,
        _ attempt: (Int) async throws -> Value
    ) async throws -> Value {
        var number = 1
        while true {
            do {
                return try await attempt(number)
            } catch {
                guard number < attempts, isPassing(error) else { throw error }
                number += 1
                try await Task.sleep(for: delay)
            }
        }
    }
}
