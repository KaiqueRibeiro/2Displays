import Foundation
import Testing
import TestSupport

/// `lossless-bench` runs as a process, marked as a test: synthetic frames only, small, with the
/// real Compression framework and the real GPU.
@Suite("2displays-probe lossless-bench (CLI)", .serialized)
struct ProbeLosslessBenchCLITests {
    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    @Test("Every cell comes back byte for byte, and the report has the ratio, the times and the GPU")
    func small() throws {
        let run = try ProcessRunner.run(probe(), ["lossless-bench", "--size", "512x256", "--cell", "64,128", "--repeat", "1", "--json"], timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let report = try #require(try JSONSerialization.jsonObject(with: Data(run.standardOutput.utf8)) as? [String: Any])
        let cases = try #require(report["cases"] as? [[String: Any]])
        // Code text: 2 codecs × 2 cell sizes; noise: 2 codecs × 1 cell size.
        #expect(cases.count == 6)
        #expect(cases.allSatisfy { $0["roundTripExact"] as? Bool == true })
        let code = cases.filter { $0["content"] as? String == "código" }
        #expect(code.allSatisfy { ($0["ratio"] as? Double ?? 0) > 2 }, "\(code)")
        let noiseLZ4 = cases.first { $0["content"] as? String == "ruído" && $0["codec"] as? String == "lz4" }
        #expect(noiseLZ4?["rawCells"] as? Int == noiseLZ4?["cells"] as? Int)
        #expect(report["conversionMilliseconds"] != nil)
        #expect(report["smallCellUploadMilliseconds"] != nil)
        #expect((report["device"] as? String)?.isEmpty == false)
    }

    @Test("Invalid options are usage errors", arguments: [
        ["lossless-bench", "--size", "513x256"],
        ["lossless-bench", "--cell", "4"],
        ["lossless-bench", "--codec", "zip"],
        ["lossless-bench", "--repeat", "0"],
        ["lossless-bench", "--repeat"],
        ["lossless-bench", "--desconhecida"],
    ])
    func invalid(_ arguments: [String]) throws {
        let run = try ProcessRunner.run(probe(), arguments, timeout: 30)
        #expect(run.exitCode == 2, "\(arguments): stderr \(run.standardError)")
    }
}
