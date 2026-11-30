import Foundation

/// Reads the seconds of a session summary: how the delay of each second spreads, which range is
/// the most common, and the seconds that stuttered. It answers what the owner would otherwise
/// have to watch in the sender's window during the session.
public struct SessionReport: Codable, Equatable, Sendable {
    /// A second stutters when frames were dropped before the encoder or its p95 passed this (ms).
    public static let slowSecondMilliseconds = 150.0
    /// The ranges for the delay of one second (ms).
    public static let delayEdges: [Double] = [50, 75, 100, 150, 250, 500]
    /// The ranges for the frames dropped in one second.
    public static let dropEdges: [Double] = [1, 6, 16, 31]

    /// The seconds whose value is in `lower..<upper` (nil: open on that side).
    public struct Range: Codable, Equatable, Sendable {
        public var lower: Double?
        public var upper: Double?
        public var seconds: Int

        /// "< 50", "50–75", "≥ 500"; with `integer`, counts: "0", "1–5", "≥ 31".
        public func label(integer: Bool = false) -> String {
            let text: (Double) -> String = { String(format: "%.0f", $0) }
            switch (lower, upper) {
            case (nil, let upper?):
                return integer && upper == 1 ? "0" : "< \(text(upper))"
            case (let lower?, let upper?):
                return "\(text(lower))–\(text(integer ? upper - 1 : upper))"
            case (let lower?, nil):
                return "≥ \(text(lower))"
            case (nil, nil):
                return "todos"
            }
        }
    }

    public struct Distribution: Codable, Equatable, Sendable {
        /// Seconds with a value.
        public var seconds: Int
        public var median: Double
        public var ranges: [Range]
        /// The range with the most seconds (the lower one on a tie).
        public var mostCommon: Range
    }

    /// A second, or a run of consecutive seconds, that stuttered.
    public struct Stutter: Codable, Equatable, Sendable {
        /// When it started, in seconds since the start of the session.
        public var start: Double
        public var seconds: Int
        public var framesDropped: Int
        /// The worst p95 from capture to the screen in it (ms).
        public var worstP95: Double?
    }

    /// Intervals in the summary (0: a summary from before the per-second log).
    public var intervals: Int
    /// Seconds in which the screen changed (frames were captured). A still screen captures nothing.
    public var activeSeconds: Int
    public var captureToDisplayedP50: Distribution?
    public var captureToDisplayedP95: Distribution?
    /// The network's part: from capture to the arrival on the iMac.
    public var captureToArrivalP95: Distribution?
    public var framesDropped: Distribution?
    /// Of the frames the receiver reported, the share that reached its screen.
    public var displayedShare: Double?
    public var stutterSeconds: Int
    /// Runs of consecutive stuttering seconds.
    public var stutters: Int
    public var longestStutter: Stutter?
    /// The active seconds with the worst p95, worst first (up to five).
    public var worstSeconds: [Stutter]
    /// What changed on the screen and the check of ScreenCaptureKit's rects (#18); nil in the
    /// summaries written before, and without rects.
    public var damage: Damage?

    /// The ranges for the raw lossless bytes of one second (MB/s, BGRA before compression).
    public static let rawMegabytesEdges: [Double] = [1, 10, 50, 100, 500, 1000]

    public struct Damage: Codable, Equatable, Sendable {
        public var cell: Int
        /// The whole session's numbers.
        public var total: DamageInterval
        /// "pixels" or "pontos": the reading of the rects that missed fewer changed cells; nil
        /// before any pair was compared.
        public var unit: String?
        /// Per second with the screen changing: the BGRA bytes the lossless mode would have to
        /// send, before compression, with the right reading (MB/s).
        public var rawMegabytesPerSecond: Distribution?
        public var rawMegabytesPerSecondMax: Double?
    }

    public init(_ summary: SessionSummary) {
        let all = summary.intervals ?? []
        // Each snapshot's `seconds` is its end; it started where the previous one ended.
        let starts = [0] + all.dropLast().map(\.seconds)
        let active = zip(starts, all).filter { $0.1.framesCaptured > 0 }

        intervals = all.count
        activeSeconds = active.count
        captureToDisplayedP50 = Self.distribution(active.compactMap(\.1.captureToDisplayedP50), edges: Self.delayEdges)
        captureToDisplayedP95 = Self.distribution(active.compactMap(\.1.captureToDisplayedP95), edges: Self.delayEdges)
        captureToArrivalP95 = Self.distribution(active.compactMap(\.1.captureToArrivalP95), edges: Self.delayEdges)
        framesDropped = Self.distribution(active.map { Double($0.1.framesDropped) }, edges: Self.dropEdges)
        let reported = all.reduce(0) { $0 + $1.framesReported }
        displayedShare = reported > 0 ? Double(all.reduce(0) { $0 + $1.framesDisplayed }) / Double(reported) : nil

        var runs: [Stutter] = []
        var current: Stutter?
        var count = 0
        for (start, interval) in zip(starts, all) {
            guard Self.stutters(interval) else {
                if let run = current { runs.append(run) }
                current = nil
                continue
            }
            count += 1
            if var run = current {
                run.seconds += 1
                run.framesDropped += interval.framesDropped
                run.worstP95 = [run.worstP95, interval.captureToDisplayedP95].compactMap { $0 }.max()
                current = run
            } else {
                current = Stutter(start: start, seconds: 1, framesDropped: interval.framesDropped, worstP95: interval.captureToDisplayedP95)
            }
        }
        if let run = current { runs.append(run) }
        stutterSeconds = count
        stutters = runs.count
        // The longest run; the first one on a tie.
        longestStutter = runs.enumerated().max { a, b in
            a.element.seconds < b.element.seconds || (a.element.seconds == b.element.seconds && a.offset > b.offset)
        }?.element

        worstSeconds = active
            .compactMap { start, interval in
                interval.captureToDisplayedP95.map { Stutter(start: start, seconds: 1, framesDropped: interval.framesDropped, worstP95: $0) }
            }
            .sorted { ($0.worstP95 ?? 0) > ($1.worstP95 ?? 0) }
            .prefix(5)
            .map { $0 }
        damage = Self.damage(all)
    }

    static func damage(_ intervals: [SessionSnapshot]) -> Damage? {
        let seconds = intervals.compactMap(\.damage)
        guard !seconds.isEmpty else { return nil }
        var total = DamageInterval()
        seconds.forEach { total.add($0) }
        let unit: String? = total.audited == 0 ? nil : (total.missedAsPixels <= total.missedAsPoints ? "pixels" : "pontos")
        let cellBytes = Double(DamageAuditor.cell * DamageAuditor.cell * 4)
        let perSecond = seconds.filter { $0.frames > 0 }.map { second -> Double in
            Double(unit == "pontos" ? second.cellsAsPoints : second.cellsAsPixels) * cellBytes / 1_000_000
        }
        return Damage(
            cell: DamageAuditor.cell, total: total, unit: unit,
            rawMegabytesPerSecond: distribution(perSecond, edges: rawMegabytesEdges),
            rawMegabytesPerSecondMax: perSecond.max()
        )
    }

    /// Whether this second stuttered: frames dropped, or a slow p95.
    public static func stutters(_ interval: SessionSnapshot) -> Bool {
        guard interval.framesCaptured > 0 else { return false }
        return interval.framesDropped > 0 || (interval.captureToDisplayedP95 ?? 0) > slowSecondMilliseconds
    }

    static func distribution(_ values: [Double], edges: [Double]) -> Distribution? {
        guard !values.isEmpty else { return nil }
        let ranges = (0...edges.count).map { index -> Range in
            let lower = index == 0 ? nil : edges[index - 1]
            let upper = index < edges.count ? edges[index] : nil
            let seconds = values.filter { value in (lower.map { value >= $0 } ?? true) && (upper.map { value < $0 } ?? true) }.count
            return Range(lower: lower, upper: upper, seconds: seconds)
        }
        let mostCommon = ranges.enumerated().max { a, b in
            a.element.seconds < b.element.seconds || (a.element.seconds == b.element.seconds && a.offset > b.offset)
        }!.element
        return Distribution(seconds: values.count, median: LatencyStats.percentile(sorted: values.sorted(), 50), ranges: ranges, mostCommon: mostCommon)
    }
}
