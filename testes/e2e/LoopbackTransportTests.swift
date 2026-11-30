import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

/// The real transport (Network.framework, TCP) on 127.0.0.1, with the real responder.
@Suite("Transport and network probe on loopback", .serialized)
struct LoopbackTransportTests {
    /// A short run of every measurement.
    static var quick: NetworkProbeConfiguration {
        var configuration = NetworkProbeConfiguration()
        configuration.pingSeconds = 1
        configuration.throughputSeconds = 0.5
        configuration.videoSeconds = 0.5
        configuration.videoMegabits = [25, 50]
        configuration.clockBurstSeconds = 0.25
        configuration.responseTimeout = 2
        return configuration
    }

    @Test("Every message type crosses the real transport and gets its answer")
    func messageTypes() async throws {
        let pair = try await LoopbackPair.responder()
        defer { pair.stop() }
        let client = try pair.connect()
        let events = EventCollector()
        client.start { events.record($0) }
        defer { client.cancel() }
        #expect(await events.wait { $0.isReady })

        client.send(.hello(FakeSystem.sender()))
        client.send(.ping(Ping(sequence: 9, sentAt: MonotonicClock.now())))
        for index in 0..<3 {
            client.send(.probeData(ProbeData(phase: .video, sequence: UInt32(index), sentAt: MonotonicClock.now(), isLast: index == 2, totalPayload: 52_000)))
        }
        #expect(await events.wait { $0.messages.count >= 3 })

        let messages = events.messages
        guard case .hello(let hello) = messages.first(where: { $0.type == .hello }) else {
            Issue.record("sem hello de volta: \(messages)")
            return
        }
        #expect(hello.role == .listener)
        guard case .pong(let pong) = messages.first(where: { $0.type == .pong }) else {
            Issue.record("sem pong")
            return
        }
        #expect(pong.sequence == 9)
        #expect(pong.sentAt >= pong.receivedAt)
        guard case .stats(let report) = messages.first(where: { $0.type == .stats }) else {
            Issue.record("sem relatório")
            return
        }
        #expect(report.phase == .video)
        #expect(report.messages == 3)
        #expect(report.bytes == 3 * (52_000 + Wire.headerSize))
        #expect(report.arrivals.map(\.sequence) == [0, 1, 2])
    }

    @Test("Garbage on the stream makes the listener close the connection")
    func garbageCloses() async throws {
        let serverEvents = EventCollector()
        let pair = try await LoopbackPair.start { connection in
            connection.start { serverEvents.record($0) }
        }
        defer { pair.stop() }
        let client = try pair.connect()
        let clientEvents = EventCollector()
        client.start { clientEvents.record($0) }
        defer { client.cancel() }
        #expect(await clientEvents.wait { $0.isReady })

        client.sendRaw(Data("GET / HTTP/1.1\r\nHost: exemplo\r\n\r\n".utf8))
        #expect(await serverEvents.wait { $0.closedError != nil })
        #expect(serverEvents.closedError == .some(.protocolViolation(.badMagic(0x4745_5420))))
        #expect(await clientEvents.wait { $0.closedError != nil }, "o cliente percebe que o outro lado fechou")
    }

    @Test("A short run of every measurement passes on loopback")
    func fullRun() async throws {
        let pair = try await LoopbackPair.responder()
        defer { pair.stop() }
        let report = await NetworkProbe(configuration: Self.quick).run(connection: try pair.connect(), sender: FakeSystem.sender())

        #expect(report.passed, "erro: \(report.error ?? "")")
        #expect(report.path?.interfaceType == "loopback")
        #expect(report.receiver?.role == .listener)
        #expect(report.receiver?.system == FakeSystem.quiet)

        let ping = try #require(report.ping)
        #expect(ping.sent == 60)
        #expect(ping.answered == 60)
        #expect(ping.unanswered == 0)
        #expect(try #require(ping.roundTrip).p50 < 5)
        // Same Mac: the two clocks are the same clock.
        #expect(abs(try #require(ping.clock).offsetMilliseconds) < 1)

        let throughput = try #require(report.throughput)
        #expect(throughput.bytesReceived > 0)
        #expect(try #require(throughput.receiverMegabits) > 100)

        #expect(report.video.map(\.targetMegabits) == [25, 50])
        for video in report.video {
            #expect(video.framesSent == 30)
            #expect(video.framesReceived == 30)
            #expect(video.frameBytes == NetworkProbeConfiguration.frameBytes(megabits: video.targetMegabits, frameRate: 60))
            let delay = try #require(video.oneWayDelay)
            #expect(delay.p50 < 10, "atraso de ida em loopback: \(delay)")
            #expect(try #require(video.arrivalInterval).p50 > 10)
        }
    }

    @Test("The report is valid JSON with every field")
    func reportJSON() async throws {
        let pair = try await LoopbackPair.responder()
        defer { pair.stop() }
        var configuration = Self.quick
        configuration.videoMegabits = [25]
        let report = await NetworkProbe(configuration: configuration).run(connection: try pair.connect(), sender: FakeSystem.sender())
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(NetworkProbeReport.self, from: data)
        #expect(decoded == report)
    }

    @Test("Nobody listening: the run fails at the connection, quickly")
    func nobodyListening() async throws {
        // A port that was just free: bind, read it, release.
        let pair = try await LoopbackPair.start { $0.cancel() }
        let port = pair.port
        pair.stop()
        try await Task.sleep(for: .milliseconds(100))

        let started = Date()
        let report = await NetworkProbe(configuration: Self.quick).run(connection: try MessageConnection.connect(host: "127.0.0.1", port: port), sender: FakeSystem.sender())
        #expect(!report.passed)
        #expect(report.failedPhase == "conexão")
        #expect(Date().timeIntervalSince(started) < 5)
    }
}
