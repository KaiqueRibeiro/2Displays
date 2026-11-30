import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// `render` runs as a process, marked as a test: the receiver's Metal path off screen, with
/// synthetic frames or a stream file. Nothing is shown on the screen.
@Suite("2displays-probe render (CLI)", .serialized)
struct ProbeRenderCLITests {
    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    func json(_ text: String) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    @Test("Synthetic frames drawn by the receiver's shader match their source")
    func synthetic() throws {
        let run = try ProcessRunner.run(probe(), ["render", "--size", "640x360", "--frames", "10", "--json"], timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let result = try json(run.standardOutput)
        #expect(result["rendered"] as? Int == 10)
        #expect((result["device"] as? String)?.isEmpty == false)
        let psnr = try #require(result["psnr"] as? [String: Any])
        #expect(try #require(psnr["min"] as? Double) > 30)
        #expect((result["errors"] as? [Any])?.isEmpty == true)
    }

    @Test("A stream file is decoded by hardware and every frame drawn")
    func streamFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("2displays-render-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoded = try ProcessRunner.run(probe(), ["encode", "--size", "640x360", "--mbps", "4", "--input", "420v", "--seconds", "0.5", "--output", folder.path], timeout: 60)
        #expect(encoded.exitCode == 0, "stderr: \(encoded.standardError)")
        let file = folder.appendingPathComponent("hevc-normal-640x360-4M-420v.tlxv")
        #expect(FileManager.default.fileExists(atPath: file.path))

        let run = try ProcessRunner.run(probe(), ["render", "--file", file.path, "--json"], timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let result = try json(run.standardOutput)
        #expect(result["frames"] as? Int == 30)
        #expect(result["rendered"] as? Int == 30)
        #expect(result["width"] as? Int == 640)
    }

    @Test("Invalid render options are usage errors, and a missing file fails", arguments: [
        (["render", "--size", "641x360"], 2),
        (["render", "--frames", "0"], 2),
        (["render", "--frames"], 2),
        (["render", "--desconhecida"], 2),
        (["render", "--file", "/caminho/que/nao/existe.tlxv"], 3),
    ])
    func invalid(_ arguments: [String], _ code: Int) throws {
        let run = try ProcessRunner.run(probe(), arguments, timeout: 30)
        #expect(Int(run.exitCode) == code, "\(arguments): stderr \(run.standardError)")
    }
}
