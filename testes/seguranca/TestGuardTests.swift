import Testing
@testable import TwoDisplaysKit

/// The guard that keeps real resources out of the tests must be active inside the tests.
@Suite("Test guard")
struct TestGuardTests {
    @Test("This process is recognized as a test")
    func recognized() {
        #expect(TestEnvironment.isTesting)
    }

    @Test("Real resources are refused inside the tests")
    func refuses() {
        #expect(throws: TestEnvironmentError.realResourceInTests("o monitor virtual")) {
            try TestEnvironment.refuseInTests("o monitor virtual")
        }
    }
}
