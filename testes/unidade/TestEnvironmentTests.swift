import Testing
@testable import TwoDisplaysKit

@Suite("TestEnvironment")
struct TestEnvironmentTests {
    @Test("Recognizes the variable set by scripts/verificar")
    func variable() {
        #expect(TestEnvironment.variable == "TWODISPLAYS_TEST")
        #expect(TestEnvironment.isTesting(environment: ["TWODISPLAYS_TEST": "1"], loadedImages: []))
        #expect(!TestEnvironment.isTesting(environment: ["TWODISPLAYS_TEST": "0"], loadedImages: []))
    }

    @Test("Recognizes test bundles and test frameworks loaded in the process")
    func loadedImages() {
        #expect(TestEnvironment.isTesting(environment: [:], loadedImages: ["/x/2DisplaysPackageTests.xctest/Contents/MacOS/2DisplaysPackageTests"]))
        #expect(TestEnvironment.isTesting(environment: [:], loadedImages: ["/Library/Developer/Frameworks/Testing.framework/Testing"]))
    }

    @Test("A normal app process is not a test")
    func normalApp() {
        let images = ["/usr/lib/libSystem.B.dylib", "/System/Library/Frameworks/AppKit.framework/AppKit"]
        #expect(!TestEnvironment.isTesting(environment: ["HOME": "/tmp"], loadedImages: images))
    }

    @Test("The error message points to the simulated services")
    func message() {
        let error = TestEnvironmentError.realResourceInTests("o monitor virtual")
        #expect(error.description.contains("testes/apoio/"))
    }
}

@Suite("Log")
struct LogTests {
    @Test("The subsystem always starts with the project prefix")
    func subsystem() {
        #expect(Log.subsystem.hasPrefix(Log.subsystemPrefix))
    }
}
