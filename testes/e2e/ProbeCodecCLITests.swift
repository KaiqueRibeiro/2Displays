import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// `encode`, `decode` and `stream` run as processes, marked as tests: streams in a temporary
/// folder, loopback only, no Bonjour.
@Suite("2displays-probe encode, decode and stream (CLI)", .serialized)
struct ProbeCodecCLITests {
    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("2displays-streams-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static let small = ["--codec", "hevc", "--mode", "normal", "--size", "640x360", "--mbps", "4"]

    @Test("encode writes a stream that decode reads back, by hardware")
    func encodeThenDecode() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }

        let encoded = try ProcessRunner.run(probe(), ["encode"] + Self.small + ["--seconds", "0.5", "--output", folder.path, "--json"], timeout: 60)
        #expect(encoded.exitCode == 0, "stderr: \(encoded.standardError)")
        let results = try JSONDecoder().decode([EncodeResult].self, from: Data(encoded.standardOutput.utf8))
        let result = try #require(results.first)
        #expect(results.count == 1)
        #expect(result.frames == 30)
        #expect(result.keyFrames == 1)
        #expect(result.noReordering)
        #expect(result.profiles.first?.profile == "Main")
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("hevc-normal-640x360-4M.tlxv").path))
        #expect(FileManager.default.fileExists(atPath: folder.appendingPathComponent("encode.json").path))

        let decoded = try ProcessRunner.run(probe(), ["decode", "--dir", folder.path, "--no-pace", "--json"], timeout: 60)
        #expect(decoded.exitCode == 0, "stderr: \(decoded.standardError)")
        let decodeResults = try JSONDecoder().decode([DecodeResult].self, from: Data(decoded.standardOutput.utf8))
        let decode = try #require(decodeResults.first)
        #expect(decode.framesDecoded == 30)
        #expect(decode.usingHardware == true)
        #expect(decode.errors.isEmpty)
    }

    @Test("Two tiles become two files, decoded together")
    func tiles() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoded = try ProcessRunner.run(probe(), ["encode"] + Self.small + ["--tiles", "2", "--seconds", "0.5", "--output", folder.path], timeout: 60)
        #expect(encoded.exitCode == 0, "stderr: \(encoded.standardError)")
        #expect(encoded.standardOutput.contains("em 2 faixas"))

        let decoded = try ProcessRunner.run(probe(), ["decode", "--dir", folder.path, "--no-pace", "--json"], timeout: 60)
        #expect(decoded.exitCode == 0, "stderr: \(decoded.standardError)")
        let result = try #require(try JSONDecoder().decode([DecodeResult].self, from: Data(decoded.standardOutput.utf8)).first)
        #expect(result.tiles == 2)
        #expect(result.files.count == 2)
        #expect(result.framesDecoded == 30)
    }

    @Test("stream and decode --listen measure each other on loopback")
    func streamToListener() throws {
        let listener = try BackgroundProcess(probe(), ["decode", "--listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "60"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        }, "decode --listen não disse a porta: \(listener.standardError)")

        let run = try ProcessRunner.run(probe(), ["stream", "--host", "127.0.0.1", "--port", String(port)] + Self.small + ["--seconds", "1", "--json"], timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let report = try JSONDecoder().decode(LiveStreamReport.self, from: Data(run.standardOutput.utf8))
        #expect(report.passed)
        #expect(report.framesSent == 60)
        #expect(report.framesDecoded == 60)
        #expect(report.keyFrameSequences == [0])
        #expect(report.captureToDecoded != nil)

        let listened = listener.waitForExit(timeout: 15)
        #expect(listened.exitCode == 0, "stderr: \(listened.standardError)")
        #expect(listened.standardOutput.contains("60 quadros decodificados"), "saída: \(listened.standardOutput)")
    }

    @Test("A file that is not a stream fails with code 3")
    func notAStream() throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("lixo.tlxv")
        try Data("conteúdo fictício que não é vídeo".utf8).write(to: file)
        let result = try ProcessRunner.run(probe(), ["decode", file.path])
        #expect(result.exitCode == 3)
        #expect(result.standardOutput.contains("erro"))
    }

    @Test("Bonjour and remote hosts are refused inside the tests")
    func refusals() throws {
        let listen = try ProcessRunner.run(probe(), ["decode", "--listen", "--port", "0", "--seconds", "1"])
        #expect(listen.exitCode == 4, "stderr: \(listen.standardError)")
        let browse = try ProcessRunner.run(probe(), ["stream", "--seconds", "1"])
        #expect(browse.exitCode == 4, "stderr: \(browse.standardError)")
        let remote = try ProcessRunner.run(probe(), ["stream", "--host", "192.0.2.10", "--seconds", "1"])
        #expect(remote.exitCode == 4, "stderr: \(remote.standardError)")
    }

    @Test("Invalid codec options are usage errors", arguments: [
        ["decode"],
        ["decode", "--listen", "arquivo.tlxv"],
        ["decode", "--dir", "/tmp", "arquivo.tlxv"],
        ["encode", "--codec", "vp9"],
        ["encode", "--mode", "rapido"],
        ["encode", "--size", "100"],
        ["encode", "--size", "641x360"],
        ["encode", "--tiles", "9"],
        ["encode", "--seconds", "0"],
        ["encode", "--mbps", "0"],
        ["stream", "--port", "0"],
        ["stream", "--codec"],
    ])
    func usageErrors(arguments: [String]) throws {
        let result = try ProcessRunner.run(probe(), arguments)
        #expect(result.exitCode == 2, "argumentos: \(arguments), stderr: \(result.standardError)")
        #expect(result.standardError.contains("Uso: 2displays-probe"))
    }
}
