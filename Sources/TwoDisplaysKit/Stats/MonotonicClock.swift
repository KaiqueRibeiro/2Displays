import Darwin

/// Nanoseconds of a clock that only moves forward at a steady rate.
///
/// Each Mac has its own origin: times of the two Macs are compared only through `ClockSync`.
/// The wall clock is not used because NTP may adjust it in the middle of a measurement.
public enum MonotonicClock {
    public static func now() -> UInt64 {
        clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    }

    /// Signed difference `later - earlier` in milliseconds, valid even across different origins.
    public static func milliseconds(from earlier: UInt64, to later: UInt64) -> Double {
        Double(Int64(bitPattern: later &- earlier)) / 1_000_000
    }
}
