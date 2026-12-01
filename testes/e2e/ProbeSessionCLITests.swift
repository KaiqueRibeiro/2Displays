import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// `session-listen` and `session-send` run as processes, marked as tests: loopback only, no
/// Bonjour, synthetic frames, the receiver drawing off screen.
@Suite("2displays-probe session-listen and session-send (CLI)", .serialized)
struct ProbeSessionCLITests {
    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    @Test("session-send --lossless: the receiver's GPU picture checked pixel for pixel at the end (#19)")
    func lossless() throws {
        let listener = try BackgroundProcess(probe(), ["session-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "60"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        }, "session-listen não disse a porta: \(listener.standardError)")

        let run = try ProcessRunner.run(probe(), ["session-send", "--host", "127.0.0.1", "--port", String(port), "--size", "1280x720", "--seconds", "1", "--lossless", "--json"], timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let summary = try JSONDecoder().decode(SessionSummary.self, from: Data(run.standardOutput.utf8))
        #expect(summary.mode == .lossless)
        #expect(summary.receiver?.video?.mode == .lossless)
        #expect(summary.encoder.input == .bgra)
        #expect(summary.framesDecoded == summary.framesSent)
        #expect((summary.verify?.exact ?? 0) >= 1)
        #expect(summary.verify?.mismatchedCells == 0)

        let listened = listener.waitForExit(timeout: 15)
        #expect(listened.exitCode == 0, "stderr: \(listened.standardError)")
        #expect(listened.standardOutput.contains("Conferência da tela parada"))
    }

    @Test("session-send and session-listen run the apps' session on loopback")
    func sendAndListen() throws {
        let listener = try BackgroundProcess(probe(), ["session-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "60"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        }, "session-listen não disse a porta: \(listener.standardError)")

        let run = try ProcessRunner.run(probe(), ["session-send", "--host", "127.0.0.1", "--port", String(port), "--size", "1280x720", "--mbps", "8", "--seconds", "1", "--json"], timeout: 60)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let summary = try JSONDecoder().decode(SessionSummary.self, from: Data(run.standardOutput.utf8))
        #expect(summary.receiver?.video == VideoOffer(codec: .hevc, width: 1280, height: 720))
        #expect(summary.framesSent == 60)
        #expect(summary.framesDecoded == 60)
        #expect(summary.framesDisplayed > 0)
        #expect(summary.receiverErrors.isEmpty)
        #expect(summary.encoder.input == .yuv420v)
        #expect(run.standardError.contains("enviados"))
        let intervals = try #require(summary.intervals, "o resumo não guardou os segundos")
        #expect(!intervals.isEmpty)

        let listened = listener.waitForExit(timeout: 15)
        #expect(listened.exitCode == 0, "stderr: \(listened.standardError)")
        #expect(listened.standardOutput.contains("Sessão encerrada"))
        #expect(listened.standardOutput.contains("Encerrado: 1 sessão"))

        // The same summary, read back by session-report.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("2displays-sessoes-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try SessionLog.save(summary, in: folder)
        let report = try ProcessRunner.run(probe(), ["session-report", file.path])
        #expect(report.exitCode == 0, "stderr: \(report.standardError)")
        for expected in ["Resumo: \(file.lastPathComponent)", "Quadros: ", "Por segundo: \(intervals.count) intervalos", "mais frequente", "Travadas"] {
            #expect(report.standardOutput.contains(expected), "faltou “\(expected)”: \(report.standardOutput)")
        }
        let json = try ProcessRunner.run(probe(), ["session-report", file.path, "--json"])
        #expect(json.exitCode == 0, "stderr: \(json.standardError)")
        let parsed = try JSONDecoder().decode(ReportOutput.self, from: Data(json.standardOutput.utf8))
        #expect(parsed.file == file.lastPathComponent)
        #expect(parsed.report == SessionReport(summary))
    }

    struct ReportOutput: Decodable {
        var file: String
        var report: SessionReport
    }

    @Test("session-report never reads the real summaries inside the tests, and a bad file fails")
    func reportRefusedAndMissing() throws {
        let latest = try ProcessRunner.run(probe(), ["session-report"])
        #expect(latest.exitCode == 4, "stderr: \(latest.standardError)")
        let missing = try ProcessRunner.run(probe(), ["session-report", "/nao/existe/sessao-ficticia.json"])
        #expect(missing.exitCode == 3, "stderr: \(missing.standardError)")
    }

    @Test("Bonjour is refused inside the tests, on both sides")
    func bonjourRefused() throws {
        let listen = try ProcessRunner.run(probe(), ["session-listen", "--once", "--seconds", "1"])
        #expect(listen.exitCode == 4, "stderr: \(listen.standardError)")
        let send = try ProcessRunner.run(probe(), ["session-send", "--seconds", "1"])
        #expect(send.exitCode == 4, "stderr: \(send.standardError)")
        let remote = try ProcessRunner.run(probe(), ["session-send", "--host", "imac-ficticio.local", "--seconds", "1"])
        #expect(remote.exitCode == 4, "stderr: \(remote.standardError)")
    }

    @Test("Invalid session options are usage errors", arguments: [
        ["session-listen", "--port", "70000"],
        ["session-listen", "--seconds", "0"],
        ["session-send", "--host", "127.0.0.1", "--seconds", "0"],
        ["session-send", "--host", "127.0.0.1", "--mbps", "0"],
        ["session-send", "--host", "127.0.0.1", "--size", "8192x4608"],
        ["session-send", "--host", "127.0.0.1", "--port", "0"],
        ["session-send", "--desconhecida"],
        ["session-send", "--host", "127.0.0.1", "--via", "ar"],
        ["session-report", "a.json", "b.json"],
        ["session-report", "--desconhecida"],
    ])
    func invalid(_ arguments: [String]) throws {
        let run = try ProcessRunner.run(probe(), arguments)
        #expect(run.exitCode == 2, "\(arguments): stderr \(run.standardError)")
    }
}
