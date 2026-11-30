import Foundation

/// The clock offset during a long session: the ping exchanges of the last `windowSeconds`, and of
/// them the one with the smallest round trip (like `ClockSync`). Older exchanges are dropped, so
/// the drift between the clocks (a few parts per million) never adds up.
public struct ClockTracker: Sendable {
    public var windowSeconds: Double
    public private(set) var samples: [ClockSample] = []

    public init(windowSeconds: Double = 10) {
        self.windowSeconds = windowSeconds
    }

    public mutating func add(_ sample: ClockSample) {
        guard sample.roundTripMilliseconds >= 0 else { return }
        samples.append(sample)
        let newest = samples.map(\.t1).max() ?? sample.t1
        let window = windowSeconds * 1000
        samples.removeAll { MonotonicClock.milliseconds(from: $0.t1, to: newest) > window }
    }

    /// Remote clock minus local clock, from the window. nil before the first pong.
    public var estimate: ClockSync.Estimate? {
        guard let best = samples.min(by: { $0.roundTripMilliseconds < $1.roundTripMilliseconds }) else { return nil }
        return ClockSync.Estimate(
            offsetMilliseconds: best.offsetMilliseconds,
            uncertaintyMilliseconds: best.roundTripMilliseconds / 2,
            samples: samples.count,
            referenceTime: best.t1
        )
    }
}

extension MonotonicClock {
    /// Nanoseconds of `MonotonicClock` from a `mach_absolute_time` value (the unit of
    /// ScreenCaptureKit's display time). Both count from boot and stop during sleep.
    public static func nanoseconds(fromMachTime machTime: UInt64) -> UInt64 {
        let (numerator, denominator) = machTimebase
        let product = machTime.multipliedFullWidth(by: UInt64(numerator))
        return UInt64(denominator).dividingFullWidth((high: product.high, low: product.low)).quotient
    }

    private static let machTimebase: (UInt32, UInt32) = {
        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        return info.denom == 0 ? (1, 1) : (info.numer, info.denom)
    }()
}
