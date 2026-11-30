import Foundation
import Testing
import TwoDisplaysKit

@Suite("Clock offset (ClockSync)")
struct ClockSyncTests {
    /// The remote clock is `offset` ms ahead; the ping takes `forward` ms, the pong `back` ms,
    /// and the remote side holds it for `hold` ms.
    func sample(at local: Double, offset: Double, forward: Double, back: Double, hold: Double = 0.05) -> ClockSample {
        func ns(_ ms: Double) -> UInt64 { UInt64((ms * 1_000_000).rounded()) }
        let base = 1_000_000_000.0  // keeps every time positive
        let t1 = base + local
        let t2 = base + local + forward + offset
        let t3 = t2 + hold
        let t4 = t3 - offset + back
        return ClockSample(t1: ns(t1), t2: ns(t2), t3: ns(t3), t4: ns(t4))
    }

    @Test("Symmetric delays give the exact offset and the round trip")
    func symmetric() throws {
        let one = sample(at: 0, offset: 5_000, forward: 2, back: 2)
        #expect(abs(one.offsetMilliseconds - 5_000) < 0.001)
        #expect(abs(one.roundTripMilliseconds - 4) < 0.001)
    }

    @Test("A negative offset (remote behind) works across the clocks' origins")
    func negativeOffset() {
        let one = sample(at: 0, offset: -750, forward: 1, back: 1)
        #expect(abs(one.offsetMilliseconds + 750) < 0.001)
    }

    @Test("With asymmetric delays the error stays within the uncertainty")
    func asymmetric() throws {
        var clock = ClockSync()
        clock.add(sample(at: 0, offset: 300, forward: 3, back: 1))
        let estimate = try #require(clock.estimate)
        let error = abs(estimate.offsetMilliseconds - 300)
        #expect(abs(error - 1) < 0.001)  // (3 − 1) / 2
        #expect(error <= estimate.uncertaintyMilliseconds)
    }

    @Test("The exchange with the smallest round trip is the reference")
    func smallestRoundTrip() throws {
        var clock = ClockSync()
        clock.add(sample(at: 0, offset: 100, forward: 40, back: 2))  // queued ping: bad offset
        clock.add(sample(at: 16, offset: 100, forward: 1, back: 1))  // clean
        clock.add(sample(at: 33, offset: 100, forward: 2, back: 30))  // queued pong
        let estimate = try #require(clock.estimate)
        #expect(abs(estimate.offsetMilliseconds - 100) < 0.001)
        #expect(abs(estimate.uncertaintyMilliseconds - 1) < 0.001)
        #expect(estimate.samples == 3)
    }

    @Test("Estimates can be limited to a time range")
    func range() throws {
        var clock = ClockSync()
        let early = sample(at: 0, offset: 10, forward: 1, back: 1)
        let late = sample(at: 1_000, offset: 12, forward: 5, back: 5)
        clock.add(early)
        clock.add(late)
        let estimate = try #require(clock.estimate(sentIn: late.t1...late.t1))
        #expect(abs(estimate.offsetMilliseconds - 12) < 0.001)
        #expect(clock.estimate(sentIn: 0...1) == nil)
    }

    @Test("Two estimates interpolate the drift between them")
    func drift() throws {
        var before = ClockSync()
        before.add(sample(at: 0, offset: 100, forward: 1, back: 1))
        var after = ClockSync()
        after.add(sample(at: 20_000, offset: 101, forward: 1, back: 1))  // 50 ppm over 20 s
        let first = try #require(before.estimate)
        let second = try #require(after.estimate)
        let middle = first.referenceTime + (second.referenceTime - first.referenceTime) / 2
        let offset = try #require(ClockSync.Estimate.offset(at: middle, before: first, after: second))
        #expect(abs(offset - 100.5) < 0.001)
        #expect(ClockSync.Estimate.offset(at: middle, before: first, after: nil) == 100)
        #expect(ClockSync.Estimate.offset(at: middle, before: nil, after: nil) == nil)
    }

    @Test("A remote time converts to the local clock")
    func localTime() throws {
        var clock = ClockSync()
        let one = sample(at: 0, offset: 2_000, forward: 1, back: 1)
        clock.add(one)
        let estimate = try #require(clock.estimate)
        let local = estimate.localTime(fromRemote: one.t2)
        #expect(abs(MonotonicClock.milliseconds(from: one.t1, to: local) - 1) < 0.001)
    }
}
