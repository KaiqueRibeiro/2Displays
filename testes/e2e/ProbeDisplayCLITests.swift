import Foundation
import Testing
import TwoDisplaysKit
import TestSupport
@testable import TwoDisplaysSenderCore

/// Runs the built `2displays-probe` as a process. It never creates a display here: the dry run
/// creates nothing, and the real run is refused because the child is marked as a test.
@Suite("2displays-probe display (CLI)", .serialized)
struct ProbeDisplayCLITests {
    struct DryRun: Decodable {
        var configuration: VirtualDisplayConfiguration
        var targetPoints: PixelSize
        var targetPixels: PixelSize
    }

    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    @Test("--dry-run prints the app's descriptor as JSON: \"looks like 2560 × 1440\" first (#20)")
    func dryRun() throws {
        let result = try ProcessRunner.run(probe(), ["display", "--dry-run"])
        #expect(result.exitCode == 0, "stderr: \(result.standardError)")
        let report = try JSONDecoder().decode(DryRun.self, from: Data(result.standardOutput.utf8))
        #expect(report.configuration == .app)
        #expect(report.targetPoints == PixelSize(width: 2560, height: 1440))
        #expect(report.targetPixels == PixelSize(width: 5120, height: 2880))
    }

    @Test("--variant a, b and c are passed through to the descriptor", arguments: VirtualDisplayConfiguration.Variant.allCases)
    func variants(_ variant: VirtualDisplayConfiguration.Variant) throws {
        let result = try ProcessRunner.run(probe(), ["display", "--dry-run", "--variant", variant.rawValue])
        #expect(result.exitCode == 0)
        let report = try JSONDecoder().decode(DryRun.self, from: Data(result.standardOutput.utf8))
        #expect(report.configuration == .standard(variant: variant))
        #expect(report.targetPoints == VirtualDisplayConfiguration.standard(variant: variant).targetPoints)
    }

    @Test("--check is refused inside the tests, and no display appears")
    @MainActor
    func checkRefused() throws {
        let before = Set(DisplayInspector.onlineDisplays())
        let result = try ProcessRunner.run(probe(), ["display", "--check", "--seconds", "1"])
        #expect(result.exitCode == 4)
        #expect(result.standardError.contains("testes/apoio/"))
        #expect(result.standardOutput.isEmpty)
        #expect(Set(DisplayInspector.onlineDisplays()) == before)
    }

    @Test("Invalid options are usage errors", arguments: [
        ["display", "--unknown"],
        ["display", "--variant", "d"],
        ["display", "--seconds", "0"],
        ["display", "--seconds", "abc"],
        ["display", "--seconds"],
        ["display", "--variant", "--check"],
        ["nonexistent"],
        [],
    ])
    func usageErrors(arguments: [String]) throws {
        let result = try ProcessRunner.run(probe(), arguments)
        #expect(result.exitCode == 2, "argumentos: \(arguments)")
        #expect(result.standardError.contains("Uso: 2displays-probe"))
    }

    @Test("version prints the probe version")
    func version() throws {
        let result = try ProcessRunner.run(probe(), ["version"])
        #expect(result.exitCode == 0)
        #expect(result.standardOutput.hasPrefix("2displays-probe "))
    }
}
