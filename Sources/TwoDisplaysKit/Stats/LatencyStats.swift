import Foundation

/// Percentiles and spread of a series of values (milliseconds, unless the field says otherwise).
public struct LatencySummary: Codable, Equatable, Sendable {
    public var count: Int
    public var min: Double
    public var mean: Double
    public var p50: Double
    public var p95: Double
    public var p99: Double
    public var max: Double
    public var standardDeviation: Double
}

/// Counts per bucket. Bucket `i` holds values up to `upperBounds[i]`; the last one holds the rest.
public struct Histogram: Codable, Equatable, Sendable {
    public var upperBounds: [Double]
    public var counts: [Int]
}

public enum LatencyStats {
    /// Bucket limits for network latency (ms).
    public static let defaultBounds: [Double] = [1, 2, 5, 10, 20, 50, 100, 200, 500]

    public static func summary(_ values: [Double]) -> LatencySummary? {
        guard !values.isEmpty else { return nil }
        let sorted = values.sorted()
        let mean = values.reduce(0, +) / Double(values.count)
        let variance = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        return LatencySummary(
            count: values.count,
            min: sorted[0],
            mean: mean,
            p50: percentile(sorted: sorted, 50),
            p95: percentile(sorted: sorted, 95),
            p99: percentile(sorted: sorted, 99),
            max: sorted[sorted.count - 1],
            standardDeviation: variance.squareRoot()
        )
    }

    /// Linear interpolation between the closest ranks (the usual definition in spreadsheets and numpy).
    public static func percentile(sorted: [Double], _ percent: Double) -> Double {
        precondition(!sorted.isEmpty, "percentil de uma lista vazia")
        let position = (percent / 100) * Double(sorted.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = Swift.min(lower + 1, sorted.count - 1)
        let fraction = position - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * fraction
    }

    public static func histogram(_ values: [Double], upperBounds: [Double] = defaultBounds) -> Histogram {
        var counts = Array(repeating: 0, count: upperBounds.count + 1)
        for value in values {
            let index = upperBounds.firstIndex { value <= $0 } ?? upperBounds.count
            counts[index] += 1
        }
        return Histogram(upperBounds: upperBounds, counts: counts)
    }
}

/// Episodes of latency above a threshold, and whether they repeat at a steady interval
/// (the signature of `awdl0` scanning channels).
public struct SpikeReport: Codable, Equatable, Sendable {
    public var thresholdMilliseconds: Double
    /// Episodes: runs of samples above the threshold, merged when close together.
    public var episodes: Int
    public var samplesAbove: Int
    public var peakMilliseconds: Double?
    /// Time between the start of consecutive episodes (ms).
    public var intervals: LatencySummary?
    /// Share of the intervals within 20% of the median interval. A missed or split spike only
    /// moves a couple of intervals, so this stays high for a steady rhythm.
    public var regularShare: Double?
    /// Four or more episodes, with at least 60% of the intervals near the median.
    public var periodic: Bool
}

public enum SpikeDetector {
    /// - Parameters:
    ///   - times: when each sample was taken (seconds, increasing).
    ///   - values: the samples (ms), same order.
    ///   - mergeGap: samples above the threshold closer than this belong to the same episode (seconds).
    public static func detect(times: [Double], values: [Double], threshold: Double = 20, mergeGap: Double = 0.1) -> SpikeReport {
        precondition(times.count == values.count, "tempos e valores com tamanhos diferentes")
        var starts: [Double] = []
        var lastAbove: Double?
        var samplesAbove = 0
        var peak: Double?
        for (time, value) in zip(times, values) where value > threshold {
            samplesAbove += 1
            peak = Swift.max(peak ?? value, value)
            if let last = lastAbove, time - last <= mergeGap {
                lastAbove = time
                continue
            }
            starts.append(time)
            lastAbove = time
        }
        let intervals = zip(starts.dropFirst(), starts).map { ($0 - $1) * 1000 }
        let summary = LatencyStats.summary(intervals)
        var regularShare: Double?
        if let summary, summary.p50 > 0 {
            let near = intervals.filter { abs($0 - summary.p50) <= 0.2 * summary.p50 }.count
            regularShare = Double(near) / Double(intervals.count)
        }
        return SpikeReport(
            thresholdMilliseconds: threshold,
            episodes: starts.count,
            samplesAbove: samplesAbove,
            peakMilliseconds: peak,
            intervals: summary,
            regularShare: regularShare,
            periodic: starts.count >= 4 && (regularShare ?? 0) >= 0.6
        )
    }
}
