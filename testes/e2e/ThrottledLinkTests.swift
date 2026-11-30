import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// The network probe through `ThrottledLink`: the measurements must report what was injected.
@Suite("Network probe on a degraded link", .serialized)
struct ThrottledLinkTests {
    struct Setup {
        var pair: LoopbackPair
        var link: ThrottledLink
        var port: UInt16

        func stop() {
            link.stop()
            pair.stop()
        }
    }

    func setup() async throws -> Setup {
        let pair = try await LoopbackPair.responder()
        let link = ThrottledLink(targetPort: pair.port)
        let port = try await link.start()
        return Setup(pair: pair, link: link, port: port)
    }

    func configuration(ping: Double = 1, throughput: Double = 0, video: Double = 0, megabits: [Double] = [25]) -> NetworkProbeConfiguration {
        var configuration = NetworkProbeConfiguration()
        configuration.pingSeconds = ping
        configuration.throughputSeconds = throughput
        configuration.videoSeconds = video
        configuration.videoMegabits = megabits
        configuration.clockBurstSeconds = 0.25
        configuration.responseTimeout = 2
        return configuration
    }

    func run(_ setup: Setup, _ configuration: NetworkProbeConfiguration) async throws -> NetworkProbeReport {
        let connection = try MessageConnection.connect(host: "127.0.0.1", port: setup.port)
        return await NetworkProbe(configuration: configuration).run(connection: connection, sender: FakeSystem.sender())
    }

    @Test("Normal: everything passes, with loopback latency")
    func normal() async throws {
        let setup = try await setup()
        defer { setup.stop() }
        let report = try await run(setup, configuration(ping: 1, throughput: 0.5, video: 0.5))
        #expect(report.passed, "erro: \(report.error ?? "")")
        #expect(try #require(report.ping?.roundTrip).p50 < 5)
        #expect(report.ping?.spikes.episodes == 0)
        #expect(report.video.first?.framesReceived == 30)
    }

    @Test("Slow: the added delay shows in the round trip and the cap in the throughput")
    func slow() async throws {
        let setup = try await setup()
        defer { setup.stop() }
        // 25 ms each way and 20 Mbps.
        setup.link.set(.slow(delay: 0.025, bytesPerSecond: 2_500_000))
        let report = try await run(setup, configuration(ping: 1, throughput: 1))
        #expect(report.passed, "erro: \(report.error ?? "")")

        let rtt = try #require(report.ping?.roundTrip)
        #expect(rtt.p50 > 48 && rtt.p50 < 70, "ida e volta esperada ~50 ms: \(rtt)")
        // All above the 20 ms threshold: one long episode, not periodic.
        #expect(report.ping?.spikes.periodic == false)

        let megabits = try #require(report.throughput?.receiverMegabits)
        #expect(megabits > 12 && megabits < 24, "vazão esperada ~20 Mbps: \(megabits)")
    }

    @Test("Slow link under 50 Mbps of video: the delay grows and frames are late")
    func overloaded() async throws {
        let setup = try await setup()
        defer { setup.stop() }
        setup.link.set(.slow(delay: 0.002, bytesPerSecond: 2_500_000))  // 20 Mbps
        let report = try await run(setup, configuration(ping: 0, video: 0.5, megabits: [50]))
        #expect(report.passed, "erro: \(report.error ?? "")")
        let video = try #require(report.video.first)
        #expect(video.framesReceived == video.framesSent)
        #expect(try #require(video.lateFrames) > 0)
        #expect(try #require(video.oneWayDelay).max > 100)
        #expect(try #require(video.receiverMegabits) < 24)
    }

    @Test("Stalled for 400 ms: a spike shows in the ping")
    func stalled() async throws {
        let setup = try await setup()
        defer { setup.stop() }
        let link = setup.link
        let stall = Task {
            try await Task.sleep(for: .milliseconds(600))
            link.set(.stalled)
            try await Task.sleep(for: .milliseconds(400))
            link.set(.normal)
        }
        let report = try await run(setup, configuration(ping: 2))
        _ = try? await stall.value
        #expect(report.passed, "erro: \(report.error ?? "")")
        let ping = try #require(report.ping)
        #expect(ping.answered == ping.sent)
        #expect(ping.spikes.episodes >= 1)
        #expect(try #require(ping.spikes.peakMilliseconds) > 300)
        #expect(try #require(ping.roundTrip).max > 300)
    }

    @Test("Dropped: the run stops and says where, without waiting for the end")
    func dropped() async throws {
        let setup = try await setup()
        defer { setup.stop() }
        let link = setup.link
        let drop = Task {
            try await Task.sleep(for: .milliseconds(500))
            link.set(.dropped)
        }
        let started = Date()
        let report = try await run(setup, configuration(ping: 5))
        _ = try? await drop.value
        #expect(!report.passed)
        #expect(report.failedPhase == "ping")
        #expect(report.error != nil)
        #expect(Date().timeIntervalSince(started) < 3, "a queda deve ser percebida antes do fim dos 5 s de ping")
    }

    @Test("Stalled for good: the run reports no reply within the timeout")
    func stalledForGood() async throws {
        let setup = try await setup()
        defer { setup.stop() }
        let link = setup.link
        let stall = Task {
            try await Task.sleep(for: .milliseconds(300))
            link.set(.stalled)
        }
        let started = Date()
        let report = try await run(setup, configuration(ping: 10))
        _ = try? await stall.value
        #expect(!report.passed)
        #expect(report.failedPhase == "ping")
        #expect(report.error?.contains("sem resposta") == true, "erro: \(report.error ?? "")")
        let elapsed = Date().timeIntervalSince(started)
        #expect(elapsed > 2 && elapsed < 5, "o prazo de 2 s sem resposta: \(elapsed) s")
        #expect(try #require(report.secondsSinceLastReply) >= 2)
    }
}
