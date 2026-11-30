import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// `scripts/empacotar --check` run as a process: it assembles both apps from the debug builds,
/// signs them ad hoc (never with the real certificate inside the tests) and installs nothing.
@Suite("App packaging (scripts/empacotar --check)", .serialized)
struct AppPackagingTests {
    static let script = RepositoryFiles.root().appendingPathComponent("scripts/empacotar")

    func run(_ tool: String, _ arguments: [String]) throws -> ProcessResult {
        try ProcessRunner.run(URL(fileURLWithPath: tool), arguments, timeout: 60)
    }

    /// Assembles both apps into a temporary folder.
    func assemble() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("2displays-apps-\(UUID().uuidString)", isDirectory: true)
        let result = try ProcessRunner.run(Self.script, ["--check", "--saida", folder.path], timeout: 120)
        try #require(result.exitCode == 0, "empacotar --check: \(result.standardOutput)\n\(result.standardError)")
        return folder
    }

    @Test("Both apps are assembled, signed, for the right architecture, with no entitlements")
    func bundles() throws {
        let folder = try assemble()
        defer { try? FileManager.default.removeItem(at: folder) }
        for app in AppKind.allCases {
            let bundle = folder.appendingPathComponent(app.bundleName)
            let binary = bundle.appendingPathComponent("Contents/MacOS/\(app.executable)")
            #expect(FileManager.default.isExecutableFile(atPath: binary.path), "\(app.bundleName) sem o executável")

            let plistData = try Data(contentsOf: bundle.appendingPathComponent("Contents/Info.plist"))
            let info = try #require(try PropertyListSerialization.propertyList(from: plistData, format: nil) as? [String: Any])
            #expect(AppSelfTest.problems(info: info, app: app) == [], "\(app.bundleName)")
            #expect(info["CFBundleShortVersionString"] as? String == TwoDisplays.version)

            let verify = try run("/usr/bin/codesign", ["--verify", "--strict", bundle.path])
            #expect(verify.exitCode == 0, "codesign --verify: \(verify.standardError)")
            let archs = try run("/usr/bin/lipo", ["-archs", binary.path])
            #expect(archs.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines) == app.architecture)
            let entitlements = try run("/usr/bin/codesign", ["-d", "--entitlements", "-", bundle.path])
            #expect(!entitlements.standardOutput.contains("<key>"), "\(app.bundleName) tem entitlements")
        }
    }

    @Test("The sender's self-test passes inside its bundle; without it, the app refuses to open in the tests")
    func senderSelfTest() throws {
        let folder = try assemble()
        defer { try? FileManager.default.removeItem(at: folder) }
        let binary = folder.appendingPathComponent("2Displays.app/Contents/MacOS/2Displays")

        let selfTest = try ProcessRunner.run(binary, ["--self-test"])
        #expect(selfTest.exitCode == 0, "stdout: \(selfTest.standardOutput)")
        let report = try JSONDecoder().decode(AppSelfTestReport.self, from: Data(selfTest.standardOutput.utf8))
        #expect(report.passed)
        #expect(report.bundleIdentifier == "local.2displays.sender")
        #expect(report.version == TwoDisplays.version)

        let refused = try ProcessRunner.run(binary, [])
        #expect(refused.exitCode == 4)
        #expect(refused.standardError.contains("--self-test"))
    }

    @Test("Outside its bundle, the self-test fails and says why")
    func bareBinary() throws {
        let binary = try #require(BuildProducts.executable("TwoDisplaysSender"))
        let result = try ProcessRunner.run(binary, ["--self-test"])
        #expect(result.exitCode == 3)
        #expect(result.standardOutput.contains("não está rodando de dentro de um .app"))
    }

    @Test("The real packaging is refused inside the tests")
    func realRunRefused() throws {
        let result = try ProcessRunner.run(Self.script, ["--sem-imac"])
        #expect(result.exitCode == 4, "stdout: \(result.standardOutput)")
        #expect(result.standardOutput.contains("Recusado"))
        let usage = try ProcessRunner.run(Self.script, ["--desconhecida"])
        #expect(usage.exitCode == 2)
    }
}
