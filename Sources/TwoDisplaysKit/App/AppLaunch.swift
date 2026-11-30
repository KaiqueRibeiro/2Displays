import Foundation

/// How an app starts: `--self-test` checks the bundle and exits; inside the tests the app never
/// opens windows (it is only ever run with `--self-test` there).
public enum AppLaunch {
    public enum Decision: Equatable, Sendable {
        case selfTest
        case refuseInTests
        case run
    }

    public static func decide(arguments: [String], isTesting: Bool = TestEnvironment.isTesting) -> Decision {
        if arguments.contains("--self-test") { return .selfTest }
        return isTesting ? .refuseInTests : .run
    }

    /// Prints the self-test report as JSON and returns the exit code (0 passed, 3 failed).
    public static func runSelfTest(_ app: AppKind) -> Int32 {
        let report = AppSelfTest.run(app: app)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(report) {
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\n".utf8))
        }
        return report.passed ? 0 : 3
    }

    public static let refusalMessage = "Os testes não abrem as janelas dos apps: use --self-test."
}
