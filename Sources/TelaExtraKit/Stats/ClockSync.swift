import Foundation

/// One ping/pong exchange, NTP style.
///
/// - `t1`: ping sent (local clock)
/// - `t2`: ping received (remote clock)
/// - `t3`: pong sent (remote clock)
/// - `t4`: pong received (local clock)
public struct ClockSample: Equatable, Sendable {
    public var t1: UInt64
    public var t2: UInt64
    public var t3: UInt64
    public var t4: UInt64

    public init(t1: UInt64, t2: UInt64, t3: UInt64, t4: UInt64) {
        self.t1 = t1
        self.t2 = t2
        self.t3 = t3
        self.t4 = t4
    }

    public init(pong: Pong, receivedAt t4: UInt64) {
        self.init(t1: pong.pingSentAt, t2: pong.receivedAt, t3: pong.sentAt, t4: t4)
    }

    /// Time on the network, without the time the remote side held the ping (ms).
    public var roundTripMilliseconds: Double {
        MonotonicClock.milliseconds(from: t1, to: t4) - MonotonicClock.milliseconds(from: t2, to: t3)
    }

    /// Remote clock minus local clock (ms), exact when both directions take the same time.
    public var offsetMilliseconds: Double {
        (MonotonicClock.milliseconds(from: t1, to: t2) + MonotonicClock.milliseconds(from: t4, to: t3)) / 2
    }
}

/// Estimates the offset between the two clocks from many exchanges.
///
/// The exchange with the smallest round trip is the one least disturbed by queues, so its offset
/// is the reference; the error is at most half of that round trip.
public struct ClockSync: Sendable {
    public struct Estimate: Codable, Equatable, Sendable {
        /// Remote clock minus local clock (ms).
        public var offsetMilliseconds: Double
        /// Upper bound of the error (ms): half of the smallest round trip.
        public var uncertaintyMilliseconds: Double
        public var samples: Int
        /// When the reference exchange started (local clock), to interpolate between two estimates.
        public var referenceTime: UInt64

        public init(offsetMilliseconds: Double, uncertaintyMilliseconds: Double, samples: Int, referenceTime: UInt64) {
            self.offsetMilliseconds = offsetMilliseconds
            self.uncertaintyMilliseconds = uncertaintyMilliseconds
            self.samples = samples
            self.referenceTime = referenceTime
        }

        /// Converts a remote time to the local clock.
        public func localTime(fromRemote remote: UInt64) -> UInt64 {
            let offset = Int64((offsetMilliseconds * 1_000_000).rounded())
            return remote &- UInt64(bitPattern: offset)
        }

        /// The offset at `time` (local clock), on the line through two estimates.
        /// The clocks of two Macs drift apart by a few parts per million.
        public static func offset(at time: UInt64, before: Estimate?, after: Estimate?) -> Double? {
            switch (before, after) {
            case (nil, nil):
                return nil
            case (let one?, nil), (nil, let one?):
                return one.offsetMilliseconds
            case (let first?, let second?):
                let span = MonotonicClock.milliseconds(from: first.referenceTime, to: second.referenceTime)
                guard span > 0 else { return (first.offsetMilliseconds + second.offsetMilliseconds) / 2 }
                let position = MonotonicClock.milliseconds(from: first.referenceTime, to: time) / span
                return first.offsetMilliseconds + (second.offsetMilliseconds - first.offsetMilliseconds) * position
            }
        }
    }

    public private(set) var samples: [ClockSample] = []

    public init() {}

    public mutating func add(_ sample: ClockSample) {
        samples.append(sample)
    }

    public var estimate: Estimate? {
        Self.estimate(samples)
    }

    /// The estimate from the exchanges whose ping left inside `range` (local clock).
    public func estimate(sentIn range: ClosedRange<UInt64>) -> Estimate? {
        Self.estimate(samples.filter { range.contains($0.t1) })
    }

    private static func estimate(_ samples: [ClockSample]) -> Estimate? {
        let valid = samples.filter { $0.roundTripMilliseconds >= 0 }
        guard let best = valid.min(by: { $0.roundTripMilliseconds < $1.roundTripMilliseconds }) else { return nil }
        return Estimate(
            offsetMilliseconds: best.offsetMilliseconds,
            uncertaintyMilliseconds: best.roundTripMilliseconds / 2,
            samples: valid.count,
            referenceTime: best.t1
        )
    }
}
