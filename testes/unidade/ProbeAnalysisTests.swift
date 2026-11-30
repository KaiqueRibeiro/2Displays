import Foundation
import Testing
import TwoDisplaysKit

@Suite("Network probe analysis")
struct ProbeAnalysisTests {
    func ns(_ ms: Double) -> UInt64 { UInt64((ms * 1_000_000).rounded()) }

    @Test("Ping: answered, unanswered and the round trip")
    func ping() throws {
        let base: UInt64 = 5_000_000_000
        let pongs = (0..<10).map { index -> ProbeAnalysis.ReceivedPong in
            let t1 = base + ns(Double(index) * 16.667)
            // Remote clock 1 s ahead, 2 ms each way, held 0.1 ms.
            let t2 = t1 + ns(1_002)
            let t3 = t2 + ns(0.1)
            return .init(pong: Pong(sequence: UInt32(index), pingSentAt: t1, receivedAt: t2, sentAt: t3), receivedAt: t3 - ns(1_000) + ns(2))
        }
        let result = ProbeAnalysis.ping(sent: 12, pongs: pongs.shuffled(), phaseStart: base, seconds: 0.2, rate: 60, spikeThreshold: 20)
        #expect(result.sent == 12)
        #expect(result.answered == 10)
        #expect(result.unanswered == 2)
        let rtt = try #require(result.roundTrip)
        #expect(abs(rtt.p50 - 4) < 0.001)
        #expect(result.spikes.episodes == 0)
        let clock = try #require(result.clock)
        #expect(abs(clock.offsetMilliseconds - 1_000) < 0.001)
    }

    @Test("Throughput on the receiver counts from the first arrival")
    func throughput() throws {
        // 11 messages of 1 MB; the last 10 arrive in 0.1 s: 800 Mbps.
        let report = ReceiverReport(phase: .throughput, messages: 11, bytes: 11_000_000, firstArrivalAt: ns(1_000), firstMessageBytes: 1_000_000, lastArrivalAt: ns(1_100))
        let result = ProbeAnalysis.throughput(seconds: 0.1, bytesSent: 11_000_000, sendNanoseconds: 100_000_000, report: report)
        #expect(abs(try #require(result.receiverMegabits) - 800) < 0.001)
        #expect(abs(result.senderMegabits - 880) < 0.001)
        #expect(result.bytesReceived == 11_000_000)
    }

    @Test("Video: one-way delay on one clock, intervals, jitter and late frames")
    func video() throws {
        let base: UInt64 = 2_000_000_000
        let period = 1000.0 / 60
        let offset = 250.0  // remote ahead
        // Delays of 5 ms, except frame 5, 40 ms late (then the next one arrives right behind it).
        let delays: [Double] = [5, 5, 5, 5, 5, 40, 30, 5, 5, 5]
        let sendTimes = (0..<delays.count).map { base + ns(Double($0) * period) }
        let arrivals = zip(sendTimes, delays).enumerated().map { index, pair in
            ReceiverReport.Arrival(sequence: UInt32(index), sentAt: pair.0, arrivedAt: pair.0 + ns(pair.1 + offset))
        }
        let report = ReceiverReport(phase: .video, messages: arrivals.count, bytes: arrivals.count * 52_083, firstArrivalAt: arrivals.first?.arrivedAt, firstMessageBytes: 52_083, lastArrivalAt: arrivals.last?.arrivedAt, arrivals: arrivals.shuffled())
        let clock = ClockSync.Estimate(offsetMilliseconds: offset, uncertaintyMilliseconds: 1, samples: 60, referenceTime: base)

        let result = ProbeAnalysis.video(.init(
            targetMegabits: 25, frameRate: 60, frameBytes: 52_083, seconds: Double(delays.count) / 60,
            sendTimes: sendTimes, report: report, clockBefore: clock, clockAfter: nil,
            pongsUnderLoad: [], maxBytesInFlight: 100_000
        ))
        #expect(result.framesSent == 10)
        #expect(result.framesReceived == 10)
        let delay = try #require(result.oneWayDelay)
        #expect(abs(delay.min - 5) < 0.001)
        #expect(abs(delay.max - 40) < 0.001)
        #expect(result.lateFrames == 1)  // only 40 ms passes 2 × 16.7 ms
        #expect(abs(result.lateThresholdMilliseconds - 2 * period) < 1e-9)
        let interval = try #require(result.arrivalInterval)
        #expect(abs(interval.max - (period + 35)) < 0.01)
        #expect(abs(try #require(result.sendInterval).p50 - period) < 0.01)
        #expect(try #require(result.arrivalJitterP99) > 30)
    }

    @Test("Without a clock estimate there is no one-way delay, but the intervals remain")
    func videoWithoutClock() throws {
        let arrivals = (0..<3).map { ReceiverReport.Arrival(sequence: UInt32($0), sentAt: ns(Double($0) * 16), arrivedAt: ns(Double($0) * 17)) }
        let report = ReceiverReport(phase: .video, messages: 3, bytes: 3, arrivals: arrivals)
        let result = ProbeAnalysis.video(.init(
            targetMegabits: 25, frameRate: 60, frameBytes: 1, seconds: 0.05, sendTimes: arrivals.map(\.sentAt),
            report: report, clockBefore: nil, clockAfter: nil, pongsUnderLoad: [], maxBytesInFlight: 0
        ))
        #expect(result.oneWayDelay == nil)
        #expect(result.lateFrames == nil)
        #expect(abs(try #require(result.arrivalInterval).p50 - 17) < 0.001)
    }
}
