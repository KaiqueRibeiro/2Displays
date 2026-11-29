import Foundation

/// Turns the raw times of each measurement into results. Pure functions, tested on their own.
public enum ProbeAnalysis {
    /// A pong and the time it arrived (local clock).
    public struct ReceivedPong: Equatable, Sendable {
        public var pong: Pong
        public var receivedAt: UInt64

        public init(pong: Pong, receivedAt: UInt64) {
            self.pong = pong
            self.receivedAt = receivedAt
        }

        public var sample: ClockSample { ClockSample(pong: pong, receivedAt: receivedAt) }
    }

    public static func ping(sent: Int, pongs: [ReceivedPong], phaseStart: UInt64, seconds: Double, rate: Double, spikeThreshold: Double) -> PingResult {
        let ordered = pongs.sorted { $0.pong.pingSentAt < $1.pong.pingSentAt }
        let roundTrips = ordered.map(\.sample.roundTripMilliseconds)
        let times = ordered.map { MonotonicClock.milliseconds(from: phaseStart, to: $0.pong.pingSentAt) / 1000 }
        var clock = ClockSync()
        ordered.forEach { clock.add($0.sample) }
        return PingResult(
            seconds: seconds,
            rate: rate,
            sent: sent,
            answered: ordered.count,
            unanswered: max(0, sent - ordered.count),
            roundTrip: LatencyStats.summary(roundTrips),
            histogram: LatencyStats.histogram(roundTrips),
            spikes: SpikeDetector.detect(times: times, values: roundTrips, threshold: spikeThreshold),
            clock: clock.estimate
        )
    }

    /// Megabits per second, or nil without a positive interval.
    public static func megabits(bytes: Int, nanoseconds: Double) -> Double? {
        guard nanoseconds > 0, bytes > 0 else { return nil }
        return Double(bytes) * 8 / nanoseconds * 1000
    }

    public static func throughput(seconds: Double, bytesSent: Int, sendNanoseconds: Double, report: ReceiverReport?) -> ThroughputResult {
        var receiverMegabits: Double?
        if let report, let first = report.firstArrivalAt, let last = report.lastArrivalAt {
            // The first message arrived at `first`: only what came after it counts for the rate.
            let span = MonotonicClock.milliseconds(from: first, to: last) * 1_000_000
            receiverMegabits = megabits(bytes: report.bytes - report.firstMessageBytes, nanoseconds: span)
        }
        return ThroughputResult(
            seconds: seconds,
            bytesSent: bytesSent,
            senderMegabits: megabits(bytes: bytesSent, nanoseconds: sendNanoseconds) ?? 0,
            bytesReceived: report?.bytes ?? 0,
            receiverMegabits: receiverMegabits
        )
    }

    public struct VideoInput: Sendable {
        public var targetMegabits: Double
        public var frameRate: Double
        public var frameBytes: Int
        public var seconds: Double
        /// Sending time of each frame, by sequence (local clock).
        public var sendTimes: [UInt64]
        public var report: ReceiverReport?
        public var clockBefore: ClockSync.Estimate?
        public var clockAfter: ClockSync.Estimate?
        public var pongsUnderLoad: [ReceivedPong]
        public var maxBytesInFlight: Int

        public init(targetMegabits: Double, frameRate: Double, frameBytes: Int, seconds: Double, sendTimes: [UInt64], report: ReceiverReport?, clockBefore: ClockSync.Estimate?, clockAfter: ClockSync.Estimate?, pongsUnderLoad: [ReceivedPong], maxBytesInFlight: Int) {
            self.targetMegabits = targetMegabits
            self.frameRate = frameRate
            self.frameBytes = frameBytes
            self.seconds = seconds
            self.sendTimes = sendTimes
            self.report = report
            self.clockBefore = clockBefore
            self.clockAfter = clockAfter
            self.pongsUnderLoad = pongsUnderLoad
            self.maxBytesInFlight = maxBytesInFlight
        }
    }

    public static func video(_ input: VideoInput) -> VideoResult {
        let period = 1000 / input.frameRate
        let lateThreshold = 2 * period
        let arrivals = (input.report?.arrivals ?? []).sorted { $0.sequence < $1.sequence }

        // One-way delay: the raw difference crosses the two clocks, the offset brings it to one.
        var oneWay: [Double] = []
        if input.clockBefore != nil || input.clockAfter != nil {
            for arrival in arrivals {
                guard let offset = ClockSync.Estimate.offset(at: arrival.sentAt, before: input.clockBefore, after: input.clockAfter) else { continue }
                oneWay.append(MonotonicClock.milliseconds(from: arrival.sentAt, to: arrival.arrivedAt) - offset)
            }
        }

        let arrivalIntervals = zip(arrivals.dropFirst(), arrivals).map { MonotonicClock.milliseconds(from: $1.arrivedAt, to: $0.arrivedAt) }
        let sendIntervals = zip(input.sendTimes.dropFirst(), input.sendTimes).map { MonotonicClock.milliseconds(from: $1, to: $0) }
        let deviations = arrivalIntervals.map { abs($0 - period) }.sorted()

        var receiverMegabits: Double?
        if let report = input.report, let first = report.firstArrivalAt, let last = report.lastArrivalAt {
            let span = MonotonicClock.milliseconds(from: first, to: last) * 1_000_000
            receiverMegabits = megabits(bytes: report.bytes - report.firstMessageBytes, nanoseconds: span)
        }

        return VideoResult(
            targetMegabits: input.targetMegabits,
            frameRate: input.frameRate,
            frameBytes: input.frameBytes,
            seconds: input.seconds,
            framesSent: input.sendTimes.count,
            framesReceived: arrivals.count,
            oneWayDelay: LatencyStats.summary(oneWay),
            arrivalInterval: LatencyStats.summary(arrivalIntervals),
            sendInterval: LatencyStats.summary(sendIntervals),
            arrivalJitterP99: deviations.isEmpty ? nil : LatencyStats.percentile(sorted: deviations, 99),
            lateFrames: oneWay.isEmpty ? nil : oneWay.filter { $0 > lateThreshold }.count,
            lateThresholdMilliseconds: lateThreshold,
            roundTripUnderLoad: LatencyStats.summary(input.pongsUnderLoad.map(\.sample.roundTripMilliseconds)),
            maxBytesInFlight: input.maxBytesInFlight,
            receiverMegabits: receiverMegabits,
            clockBefore: input.clockBefore,
            clockAfter: input.clockAfter
        )
    }
}
