import Foundation
import Testing
import TwoDisplaysKit
import TestSupport

@Suite("Latency statistics and spikes")
struct LatencyStatsTests {
    @Test("Percentiles interpolate between ranks")
    func percentiles() throws {
        let values = (1...100).map(Double.init)
        let summary = try #require(LatencyStats.summary(values.shuffled()))
        #expect(summary.count == 100)
        #expect(summary.min == 1)
        #expect(summary.max == 100)
        #expect(abs(summary.mean - 50.5) < 1e-9)
        #expect(abs(summary.p50 - 50.5) < 1e-9)
        #expect(abs(summary.p95 - 95.05) < 1e-9)
        #expect(abs(summary.p99 - 99.01) < 1e-9)
        #expect(abs(summary.standardDeviation - 28.866_070_047_722_118) < 1e-9)
    }

    @Test("An empty series has no summary; one value is every percentile")
    func edges() throws {
        #expect(LatencyStats.summary([]) == nil)
        let one = try #require(LatencyStats.summary([7]))
        #expect(one.p50 == 7 && one.p99 == 7 && one.standardDeviation == 0)
    }

    @Test("The histogram puts each value in the first bucket that holds it")
    func histogram() {
        let histogram = LatencyStats.histogram([0.5, 1, 1.5, 20, 20.1, 499, 501, 10_000], upperBounds: [1, 2, 20, 500])
        #expect(histogram.counts == [2, 1, 1, 2, 2])
        #expect(histogram.counts.reduce(0, +) == 8)
    }

    /// 60 Hz samples of 3 ms, with spikes of `spike` ms lasting `width` samples at the given times.
    func series(seconds: Double, spikesAt starts: [Double], width: Int = 3, spike: Double = 80) -> (times: [Double], values: [Double]) {
        let count = Int(seconds * 60)
        let times = (0..<count).map { Double($0) / 60 }
        var values = Array(repeating: 3.0, count: count)
        for start in starts {
            let first = Int((start * 60).rounded())
            for index in first..<min(first + width, count) { values[index] = spike }
        }
        return (times, values)
    }

    @Test("Spikes every second are an episode each, and periodic")
    func periodicSpikes() throws {
        let (times, values) = series(seconds: 10, spikesAt: (1...9).map(Double.init))
        let report = SpikeDetector.detect(times: times, values: values, threshold: 20)
        #expect(report.episodes == 9)
        #expect(report.samplesAbove == 27)
        #expect(report.peakMilliseconds == 80)
        let intervals = try #require(report.intervals)
        #expect(abs(intervals.p50 - 1000) < 20)
        #expect(report.periodic)
    }

    @Test("A steady rhythm stays periodic with one missed and one split spike")
    func periodicWithOutliers() throws {
        // Every 0.5 s for 15 s, without the one at 4.0 s and with an extra one at 7.15 s.
        var starts = stride(from: 0.5, through: 15, by: 0.5).filter { $0 != 4.0 }
        starts.append(7.15)
        let (times, values) = series(seconds: 16, spikesAt: starts.sorted())
        let report = SpikeDetector.detect(times: times, values: values, threshold: 20)
        #expect(report.episodes == starts.count)
        let intervals = try #require(report.intervals)
        #expect(abs(intervals.p50 - 500) < 20)
        #expect(try #require(report.regularShare) > 0.85)
        #expect(report.periodic)
    }

    @Test("Spikes at irregular times are not periodic")
    func irregularSpikes() {
        let (times, values) = series(seconds: 20, spikesAt: [0.5, 1.1, 4.0, 4.4, 9.7, 15.2, 15.9])
        let report = SpikeDetector.detect(times: times, values: values, threshold: 20)
        #expect(report.episodes == 7)
        #expect(!report.periodic)
    }

    @Test("Three episodes are too few to call periodic")
    func fewSpikes() {
        let (times, values) = series(seconds: 5, spikesAt: [1, 2, 3])
        let report = SpikeDetector.detect(times: times, values: values, threshold: 20)
        #expect(report.episodes == 3)
        #expect(!report.periodic)
    }

    @Test("A quiet link has no spikes")
    func quiet() {
        let (times, values) = series(seconds: 5, spikesAt: [])
        let report = SpikeDetector.detect(times: times, values: values, threshold: 20)
        #expect(report.episodes == 0)
        #expect(report.peakMilliseconds == nil)
        #expect(report.intervals == nil)
        #expect(report.regularShare == nil)
        #expect(!report.periodic)
    }
}
