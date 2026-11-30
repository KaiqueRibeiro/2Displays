import Foundation
import TwoDisplaysKit

/// Runs a built executable as a child process, always marked as running inside the tests.
public struct ProcessResult: Sendable {
    public var exitCode: Int32
    public var standardOutput: String
    public var standardError: String
    public var timedOut: Bool
}

public enum ProcessRunnerError: Error, CustomStringConvertible {
    case outputNotClosed(TimeInterval)

    public var description: String {
        switch self {
        case .outputNotClosed(let seconds):
            return "A saída do processo não fechou \(Int(seconds)) s depois de ele encerrar (descritor herdado por outro processo?)"
        }
    }
}

/// Waits for a child to end without `waitUntilExit()`.
///
/// `waitUntilExit()` waits for a notification on the run loop of the thread that launched the
/// process. In an `async` test the code moves to another thread after an `await`, and the wait
/// never ends (2026-11-29). `isRunning` does not depend on that.
public enum ProcessExit {
    public static func wait(_ process: Process, timeout: TimeInterval = 10) {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
            while process.isRunning { Thread.sleep(forTimeInterval: 0.01) }
        }
    }
}

/// Suites that use this must be `.serialized`: a child spawned in parallel inherits the write end of
/// the other tests' pipes, and their readers would never see end-of-file while it lives.
public enum ProcessRunner {
    public static func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval = 30) throws -> ProcessResult {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[TestEnvironment.variable] = "1"
        process.environment = environment

        let output = Pipe()
        let error = Pipe()
        process.standardOutput = output
        process.standardError = error
        try process.run()
        // The child has its own copies. Without closing ours, the readers never reach end-of-file.
        try? output.fileHandleForWriting.close()
        try? error.fileHandleForWriting.close()

        // Reads both pipes while waiting, so a large output never blocks the child.
        let collected = Collected()
        let group = DispatchGroup()
        let outputReader = output.fileHandleForReading
        let errorReader = error.fileHandleForReading
        group.enter()
        DispatchQueue.global().async {
            collected.set(\.output, outputReader.readDataToEndOfFile())
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            collected.set(\.error, errorReader.readDataToEndOfFile())
            group.leave()
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let timedOut = process.isRunning
        if timedOut {
            process.terminate()
        }
        ProcessExit.wait(process)

        let grace: TimeInterval = 5
        guard group.wait(timeout: .now() + grace) == .success else {
            throw ProcessRunnerError.outputNotClosed(grace)
        }

        return ProcessResult(
            exitCode: process.terminationStatus,
            standardOutput: String(decoding: collected.get(\.output), as: UTF8.self),
            standardError: String(decoding: collected.get(\.error), as: UTF8.self),
            timedOut: timedOut
        )
    }

    private final class Collected: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = Storage()

        struct Storage {
            var output = Data()
            var error = Data()
        }

        func set(_ keyPath: WritableKeyPath<Storage, Data>, _ data: Data) {
            lock.withLock { storage[keyPath: keyPath] = data }
        }

        func get(_ keyPath: KeyPath<Storage, Data>) -> Data {
            lock.withLock { storage[keyPath: keyPath] }
        }
    }
}
