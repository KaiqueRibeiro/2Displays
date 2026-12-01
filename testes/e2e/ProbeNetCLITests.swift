import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// `net-listen` and `net-run` run as processes, marked as tests: loopback only, no Bonjour.
@Suite("2displays-probe net-listen and net-run (CLI)", .serialized)
struct ProbeNetCLITests {
    func probe() throws -> URL {
        try #require(
            BuildProducts.executable("2displays-probe"),
            "2displays-probe não foi encontrado ao lado dos testes: rode scripts/verificar, que compila antes"
        )
    }

    static let quickRun = ["--ping-seconds", "0.5", "--throughput-seconds", "0.3", "--video-seconds", "0.3", "--video-mbps", "25"]

    @Test("net-listen and net-run measure each other on loopback")
    func listenAndRun() throws {
        let listener = try BackgroundProcess(probe(), ["net-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "30"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        }, "net-listen não disse a porta: \(listener.standardError)")

        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", String(port), "--json"] + Self.quickRun)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let report = try JSONDecoder().decode(NetworkProbeReport.self, from: Data(run.standardOutput.utf8))
        #expect(report.passed)
        #expect(report.ping?.answered == report.ping?.sent)
        #expect(report.receiver?.role == .listener)
        #expect(report.video.first?.framesReceived == report.video.first?.framesSent)
        #expect(run.standardError.contains("Ping a 60 Hz"))

        let listened = listener.waitForExit(timeout: 10)
        #expect(listened.exitCode == 0, "stderr: \(listened.standardError)")
        #expect(listened.standardOutput.contains("Sessão encerrada"))
        #expect(listened.standardOutput.contains("Encerrado: 1 sessão"))
    }

    @Test("With --tls on both sides, the probe runs over TLS 1.2 with the measurement key, and says so")
    func tls() throws {
        let listener = try BackgroundProcess(probe(), ["net-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "30", "--tls"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        }, "net-listen não disse a porta: \(listener.standardError)")

        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", String(port), "--json", "--tls"] + Self.quickRun)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let report = try JSONDecoder().decode(NetworkProbeReport.self, from: Data(run.standardOutput.utf8))
        #expect(report.passed)
        #expect(report.tls == "TLS 1.2 · 0xCCAC")
        #expect((report.throughput?.receiverMegabits ?? 0) > 0)
        #expect(report.video.first?.framesReceived == report.video.first?.framesSent)
        _ = listener.waitForExit(timeout: 10)
    }

    @Test("--via cabo keeps the connection off the Wi-Fi; on loopback, which is not Wi-Fi, it still runs (#25)")
    func viaCable() throws {
        let listener = try BackgroundProcess(probe(), ["net-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "30"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        })
        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", String(port), "--json", "--via", "cabo"] + Self.quickRun)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let report = try JSONDecoder().decode(NetworkProbeReport.self, from: Data(run.standardOutput.utf8))
        #expect(report.passed)
        #expect(report.path?.interfaceType == "loopback")
        _ = listener.waitForExit(timeout: 10)
    }

    @Test("TLS on one side only: no measurement, a failure (never plain bytes taken for TLS)")
    func tlsOnOneSide() throws {
        let listener = try BackgroundProcess(probe(), ["net-listen", "--no-bonjour", "--port", "0", "--seconds", "20", "--tls"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        })
        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", String(port), "--json"] + Self.quickRun, timeout: 30)
        #expect(run.exitCode == 3, "stderr: \(run.standardError)")
        if let report = try? JSONDecoder().decode(NetworkProbeReport.self, from: Data(run.standardOutput.utf8)) {
            #expect(!report.passed)
            #expect(report.throughput == nil)
        }
    }

    @Test("With --once, a connection that closes without a hello does not end the listener")
    func raceLoserDoesNotCount() async throws {
        // Connecting by a Bonjour name races several addresses; the losers close at once.
        let listener = try BackgroundProcess(probe(), ["net-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "30"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        })

        let loser = try MessageConnection.connect(host: "127.0.0.1", port: port)
        let events = EventCollector()
        loser.start { events.record($0) }
        #expect(await events.wait { $0.isReady })
        loser.cancel()
        #expect(listener.waitForLine { $0.contains("antes da apresentação") ? true : nil } == true)

        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", String(port), "--json"] + Self.quickRun)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        let listened = listener.waitForExit(timeout: 10)
        #expect(listened.standardOutput.contains("Encerrado: 1 sessão"), "saída: \(listened.standardOutput)")
    }

    @Test("net-run prints a readable table without --json")
    func table() throws {
        let listener = try BackgroundProcess(probe(), ["net-listen", "--no-bonjour", "--port", "0", "--once", "--seconds", "30"])
        defer { listener.terminate() }
        let port = try #require(listener.waitForLine { line -> UInt16? in
            guard let range = line.range(of: "Escutando na porta ") else { return nil }
            return UInt16(line[range.upperBound...].prefix { $0.isNumber })
        })
        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", String(port)] + Self.quickRun)
        #expect(run.exitCode == 0, "stderr: \(run.standardError)")
        for text in ["Interface: loopback", "Ping (60 Hz", "ida e volta (ms)", "Vazão", "Vídeo 25 Mbps", "atraso de ida (ms)"] {
            #expect(run.standardOutput.contains(text), "falta \"\(text)\" em:\n\(run.standardOutput)")
        }
        _ = listener.waitForExit(timeout: 10)
    }

    @Test("Bonjour is refused inside the tests, on both sides")
    func bonjourRefused() throws {
        let listen = try ProcessRunner.run(probe(), ["net-listen", "--port", "0", "--seconds", "1"])
        #expect(listen.exitCode == 4, "stderr: \(listen.standardError)")
        #expect(listen.standardError.contains("Bonjour"))

        let run = try ProcessRunner.run(probe(), ["net-run", "--ping-seconds", "1"])
        #expect(run.exitCode == 4, "stderr: \(run.standardError)")
        #expect(run.standardError.contains("Bonjour"))
    }

    @Test("A host outside loopback is refused inside the tests")
    func remoteRefused() throws {
        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "192.0.2.10", "--ping-seconds", "1"])
        #expect(run.exitCode == 4)
        #expect(run.standardError.contains("rede da casa"))
    }

    @Test("Nobody listening: net-run fails with code 3")
    func nobodyListening() throws {
        // Port 1 on loopback: nothing listens there, and connecting is refused at once.
        let run = try ProcessRunner.run(probe(), ["net-run", "--host", "127.0.0.1", "--port", "1", "--ping-seconds", "1"], timeout: 20)
        #expect(run.exitCode == 3, "stderr: \(run.standardError)")
        #expect(run.standardError.contains("FALHOU"))
    }

    @Test("Invalid net options are usage errors", arguments: [
        ["net-listen", "--port", "70000"],
        ["net-listen", "--seconds", "0"],
        ["net-listen", "--desconhecida"],
        ["net-run", "--port", "0"],
        ["net-run", "--ping-seconds", "-1"],
        ["net-run", "--video-mbps", "25,abc"],
        ["net-run", "--video-mbps", "0"],
        ["net-run", "--host"],
        ["net-run", "--host", "127.0.0.1", "--via", "ar"],
        ["net-run", "--via"],
    ])
    func usageErrors(arguments: [String]) throws {
        let result = try ProcessRunner.run(probe(), arguments)
        #expect(result.exitCode == 2, "argumentos: \(arguments), stderr: \(result.standardError)")
        #expect(result.standardError.contains("Uso: 2displays-probe"))
    }
}
