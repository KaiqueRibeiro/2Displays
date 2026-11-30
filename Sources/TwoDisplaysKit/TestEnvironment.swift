import Foundation
import MachO

/// Tells whether the current process is running inside the tests.
///
/// Code that touches the real system (virtual display, screen capture, Bonjour on the home
/// network, Keychain) must call `TestEnvironment.refuseInTests(_:)` first, so a test can never
/// reach it by accident.
public enum TestEnvironment {
    /// Environment variable set by `scripts/verificar` and by tests that spawn child processes.
    public static let variable = "TWODISPLAYS_TEST"

    /// Evaluated once per process.
    public static let isTesting: Bool = isTesting(
        environment: ProcessInfo.processInfo.environment,
        loadedImages: loadedImagePaths()
    )

    /// Pure version, used by the unit tests.
    public static func isTesting(environment: [String: String], loadedImages: [String]) -> Bool {
        if environment[variable] == "1" { return true }
        if environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil { return true }
        return loadedImages.contains { path in
            path.hasSuffix(".xctest") || path.contains(".xctest/")
                || path.contains("/Testing.framework/") || path.contains("/XCTest.framework/")
        }
    }

    /// Throws when called inside the tests. `what` names the real resource, for the error message.
    public static func refuseInTests(_ what: String) throws {
        if isTesting { throw TestEnvironmentError.realResourceInTests(what) }
    }

    static func loadedImagePaths() -> [String] {
        (0..<_dyld_image_count()).compactMap { index in
            _dyld_get_image_name(index).map { String(cString: $0) }
        }
    }
}

public enum TestEnvironmentError: Error, Equatable, CustomStringConvertible {
    case realResourceInTests(String)

    public var description: String {
        switch self {
        case .realResourceInTests(let what):
            return "Os testes não usam \(what) real: use o simulado de testes/apoio/."
        }
    }
}
