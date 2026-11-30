import Foundation
import TwoDisplaysKit

/// A child process that keeps running while the test does other things (a listener, for example).
/// Its output is read line by line as it comes. Always marked as running inside the tests.
///
/// Suites that use it must be `.serialized`, like `ProcessRunner`.
public final class BackgroundProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var output = Data()
    private var error = Data()
    private var outputClosed = false
    private var errorClosed = false

    public init(_ executable: URL, _ arguments: [String]) throws {
        process.executableURL = executable
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment
        environment[TestEnvironment.variable] = "1"
        process.environment = environment

        let outputPipe = Pipe()
        let errorPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = errorPipe
        outputPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.append(data, toError: false)
            if data.isEmpty { handle.readabilityHandler = nil }
        }
        errorPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            self?.append(data, toError: true)
            if data.isEmpty { handle.readabilityHandler = nil }
        }
        try process.run()
        // The child has its own copies; ours would keep the pipes open forever.
        try? outputPipe.fileHandleForWriting.close()
        try? errorPipe.fileHandleForWriting.close()
    }

    private func append(_ data: Data, toError: Bool) {
        lock.withLock {
            if toError {
                if data.isEmpty { errorClosed = true } else { error.append(data) }
            } else {
                if data.isEmpty { outputClosed = true } else { output.append(data) }
            }
        }
    }

    public var standardOutput: String { lock.withLock { String(decoding: output, as: UTF8.self) } }
    public var standardError: String { lock.withLock { String(decoding: error, as: UTF8.self) } }

    /// The first output line for which `transform` returns a value, waiting up to `timeout`.
    public func waitForLine<T>(timeout: Double = 10, _ transform: (String) -> T?) -> T? {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            for line in standardOutput.split(separator: "\n") {
                if let value = transform(String(line)) { return value }
            }
            if !process.isRunning { break }
            Thread.sleep(forTimeInterval: 0.02)
        } while Date() < deadline
        for line in standardOutput.split(separator: "\n") {
            if let value = transform(String(line)) { return value }
        }
        return nil
    }

    /// Waits for the end (terminating it after `timeout`) and returns everything it wrote.
    public func waitForExit(timeout: Double = 10) -> ProcessResult {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        let timedOut = process.isRunning
        if timedOut { process.terminate() }
        ProcessExit.wait(process)
        let closeDeadline = Date().addingTimeInterval(5)
        while !(lock.withLock { outputClosed && errorClosed }) && Date() < closeDeadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        return ProcessResult(exitCode: process.terminationStatus, standardOutput: standardOutput, standardError: standardError, timedOut: timedOut)
    }

    public func terminate() {
        if process.isRunning { process.terminate() }
    }

    deinit {
        terminate()
    }
}
