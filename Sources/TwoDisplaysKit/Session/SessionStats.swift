import CoreVideo
import Foundation

/// A captured frame, with the time it reached the screen being captured (sender clock).
public struct CapturedFrame: @unchecked Sendable {
    public var buffer: CVPixelBuffer
    public var captureTime: UInt64
    /// What changed since the frame before, as ScreenCaptureKit tells it (#18); nil when unknown.
    public var damage: FrameDamage?

    public init(buffer: CVPixelBuffer, captureTime: UInt64, damage: FrameDamage? = nil) {
        self.buffer = buffer
        self.captureTime = captureTime
        self.damage = damage
    }
}

/// Where the sender's frames come from: ScreenCaptureKit in the app, synthetic frames in the tests.
public protocol VideoFrameSource: AnyObject, Sendable {
    /// Starts delivering frames, one at a time, on the source's own queue.
    func start(_ handler: @escaping @Sendable (CapturedFrame) -> Void) async throws
    /// Stops delivering. Calling it twice is harmless.
    func stop() async
}

/// One interval of a session (one second): the sender's window shows it, and the session summary
/// keeps every one, so the numbers can be read after the session.
public struct SessionSnapshot: Codable, Equatable, Sendable {
    /// Since the start of the session.
    public var seconds: Double
    public var framesCaptured: Int
    public var framesSent: Int
    public var framesDropped: Int
    public var megabits: Double
    /// From capture to the frame out of the encoder (ms).
    public var captureToEncodedP50: Double?
    /// From capture to the frame's arrival on the iMac (ms): the network's part of the delay.
    public var captureToArrivalP95: Double?
    /// From capture to the frame on the iMac's screen (ms), for the frames reported in the interval.
    public var captureToDisplayedP50: Double?
    public var captureToDisplayedP95: Double?
    /// The frames the receiver reported in the interval, and how many of them reached its screen.
    public var framesReported: Int
    public var framesDisplayed: Int
    public var queuedBytes: Int
    public var clockUncertainty: Double?
    /// Key frames sent in the interval (#11). nil in the summaries written before.
    public var keyFrames: Int? = nil
    /// What changed on the screen in the interval, and the check of ScreenCaptureKit's rects (#18).
    /// nil without rects (synthetic frames) and in the summaries written before.
    public var damage: DamageInterval? = nil

    public init(
        seconds: Double, framesCaptured: Int, framesSent: Int, framesDropped: Int, megabits: Double,
        captureToEncodedP50: Double?, captureToArrivalP95: Double?, captureToDisplayedP50: Double?, captureToDisplayedP95: Double?,
        framesReported: Int, framesDisplayed: Int, queuedBytes: Int, clockUncertainty: Double?, keyFrames: Int? = nil,
        damage: DamageInterval? = nil
    ) {
        self.seconds = seconds
        self.framesCaptured = framesCaptured
        self.framesSent = framesSent
        self.framesDropped = framesDropped
        self.megabits = megabits
        self.captureToEncodedP50 = captureToEncodedP50
        self.captureToArrivalP95 = captureToArrivalP95
        self.captureToDisplayedP50 = captureToDisplayedP50
        self.captureToDisplayedP95 = captureToDisplayedP95
        self.framesReported = framesReported
        self.framesDisplayed = framesDisplayed
        self.queuedBytes = queuedBytes
        self.clockUncertainty = clockUncertainty
        self.keyFrames = keyFrames
        self.damage = damage
    }
}

/// The whole session, written as JSON by the sender app for the `NOTES.md`.
public struct SessionSummary: Codable, Equatable, Sendable {
    public var version: String
    public var startedAt: String
    public var seconds: Double = 0
    public var offer: VideoOffer
    public var encoder: EncoderConfiguration
    public var encoderInfo: EncoderInfo?
    public var drop: DropPolicy
    public var sender: Hello
    public var receiver: Hello?
    public var path: PathInfo?
    public var framesCaptured = 0
    public var framesSent = 0
    public var framesDropped: [String: Int] = [:]
    public var encodeErrors: [String] = []
    public var keyFrames = 0
    public var keyframeRequests = 0
    public var bytesSent = 0
    /// Average over the session, idle time included.
    public var megabits: Double?
    /// Average over the seconds in which frames were sent.
    public var megabitsWhileSending: Double?
    public var peakQueuedBytes = 0
    /// From capture to the frame out of the encoder (ms, sender clock).
    public var captureToEncoded: LatencySummary?
    /// From capture to the frame's arrival on the iMac (ms, through the clock offset).
    public var captureToArrival: LatencySummary?
    public var captureToDecoded: LatencySummary?
    public var captureToDisplayed: LatencySummary?
    /// From arrival to the frame out of the decoder (ms, receiver clock only).
    public var arrivalToDecoded: LatencySummary?
    public var framesReported = 0
    public var framesDecoded = 0
    public var framesDisplayed = 0
    /// Decoded, but a newer frame replaced it before the next vsync.
    public var framesNotDisplayed = 0
    public var receiverErrors: [String] = []
    public var usingHardwareDecoder: Bool?
    public var clock: ClockSync.Estimate?
    public var endReason: String?
    /// Every interval of the session, in order (one per second in the app). nil in the summaries
    /// written before the per-second log.
    public var intervals: [SessionSnapshot]?
    /// nil in the summaries written before 0.9.0 (all video).
    public var mode: SessionMode?
    /// Lossless: the checks of the receiver's picture once the screen was still (#19).
    public var verify: VerifyTally?
}

/// The pixel-for-pixel checks of a lossless session (#19).
public struct VerifyTally: Codable, Equatable, Sendable {
    public var sent = 0
    public var answered = 0
    /// Answers with every cell equal.
    public var exact = 0
    /// Cells that differed, over every answer.
    public var mismatchedCells = 0
    public var cellsChecked = 0

    public init() {}
}

/// Collects a session's numbers from the capture, the encoder and the receiver's reports.
/// Thread-safe: called from the source's queue, VideoToolbox's thread and the connection's queue.
final class SessionRecorder: @unchecked Sendable {
    /// Per-frame values kept for the summary (about 4.6 hours at 60 fps).
    static let maxValues = 1_000_000
    /// Intervals kept for the summary (10 hours of seconds).
    static let maxIntervals = 36_000

    private struct Interval {
        var captured = 0
        var sent = 0
        var dropped = 0
        var bytes = 0
        var captureToEncoded: [Double] = []
        var captureToArrival: [Double] = []
        var captureToDisplayed: [Double] = []
        var reported = 0
        var displayed = 0
        var keyFrames = 0
        var damage: DamageInterval?
    }

    private let lock = NSLock()
    private let start = MonotonicClock.now()
    private var summary: SessionSummary
    private var interval = Interval()
    private var lastSnapshotAt: UInt64
    private var secondsSending = 0.0
    private var captureToEncoded: [Double] = []
    private var captureToArrival: [Double] = []
    private var captureToDecoded: [Double] = []
    private var captureToDisplayed: [Double] = []
    private var arrivalToDecoded: [Double] = []
    private var intervals: [SessionSnapshot] = []

    init(summary: SessionSummary) {
        self.summary = summary
        lastSnapshotAt = start
    }

    func set(_ update: (inout SessionSummary) -> Void) {
        lock.withLock { update(&summary) }
    }

    func captured() {
        lock.withLock {
            summary.framesCaptured += 1
            interval.captured += 1
        }
    }

    /// One frame's rects and, now and then, their check (#18).
    func damaged(_ frame: DamageInterval) {
        lock.withLock {
            var damage = interval.damage ?? DamageInterval()
            damage.add(frame)
            interval.damage = damage
        }
    }

    func dropped(_ reason: DropPolicy.Reason) {
        lock.withLock {
            summary.framesDropped[reason.rawValue, default: 0] += 1
            interval.dropped += 1
        }
    }

    func queued(_ bytes: Int) {
        lock.withLock { summary.peakQueuedBytes = max(summary.peakQueuedBytes, bytes) }
    }

    func sent(bytes: Int, captureToEncoded milliseconds: Double, keyFrame: Bool) {
        lock.withLock {
            summary.framesSent += 1
            summary.bytesSent += bytes
            if keyFrame {
                summary.keyFrames += 1
                interval.keyFrames += 1
            }
            interval.sent += 1
            interval.bytes += bytes
            interval.captureToEncoded.append(milliseconds)
            Self.append(milliseconds, to: &captureToEncoded)
        }
    }

    func encodeFailed(_ error: String) {
        lock.withLock { if summary.encodeErrors.count < 50 { summary.encodeErrors.append(error) } }
    }

    func keyframeRequested() {
        lock.withLock { summary.keyframeRequests += 1 }
    }

    func verifySent() {
        lock.withLock {
            var tally = summary.verify ?? VerifyTally()
            tally.sent += 1
            summary.verify = tally
        }
    }

    func verified(_ result: VerifyResult) {
        lock.withLock {
            var tally = summary.verify ?? VerifyTally()
            tally.answered += 1
            if result.isExact { tally.exact += 1 }
            tally.mismatchedCells += result.mismatched
            tally.cellsChecked += result.cells
            summary.verify = tally
        }
    }

    /// One report of the receiver. `clock` turns its times into the sender's clock.
    func received(_ report: ReceiverReport, clock: ClockSync.Estimate?) {
        lock.withLock {
            if let decoder = report.decoder {
                summary.framesDecoded += decoder.framesDecoded
                if let hardware = decoder.usingHardware { summary.usingHardwareDecoder = hardware }
                for error in decoder.errors where summary.receiverErrors.count < 50 { summary.receiverErrors.append(error) }
            }
            for arrival in report.arrivals {
                summary.framesReported += 1
                interval.reported += 1
                if let decodedAt = arrival.decodedAt {
                    Self.append(MonotonicClock.milliseconds(from: arrival.arrivedAt, to: decodedAt), to: &arrivalToDecoded)
                    if arrival.displayedAt == nil { summary.framesNotDisplayed += 1 }
                }
                if arrival.displayedAt != nil {
                    summary.framesDisplayed += 1
                    interval.displayed += 1
                }
                guard let offset = clock?.offsetMilliseconds else { continue }
                let toArrival = MonotonicClock.milliseconds(from: arrival.sentAt, to: arrival.arrivedAt) - offset
                Self.append(toArrival, to: &captureToArrival)
                interval.captureToArrival.append(toArrival)
                if let decodedAt = arrival.decodedAt {
                    Self.append(MonotonicClock.milliseconds(from: arrival.sentAt, to: decodedAt) - offset, to: &captureToDecoded)
                }
                if let displayedAt = arrival.displayedAt {
                    let value = MonotonicClock.milliseconds(from: arrival.sentAt, to: displayedAt) - offset
                    Self.append(value, to: &captureToDisplayed)
                    interval.captureToDisplayed.append(value)
                }
            }
        }
    }

    /// The interval since the last snapshot, then a new interval.
    func snapshot(queuedBytes: Int, clock: ClockSync.Estimate?) -> SessionSnapshot {
        lock.withLock {
            let now = MonotonicClock.now()
            let elapsed = max(0.001, MonotonicClock.milliseconds(from: lastSnapshotAt, to: now) / 1000)
            if interval.sent > 0 { secondsSending += elapsed }
            let toDisplayed = interval.captureToDisplayed.sorted()
            let toArrival = interval.captureToArrival.sorted()
            let snapshot = SessionSnapshot(
                seconds: MonotonicClock.milliseconds(from: start, to: now) / 1000,
                framesCaptured: interval.captured,
                framesSent: interval.sent,
                framesDropped: interval.dropped,
                megabits: Double(interval.bytes) * 8 / elapsed / 1_000_000,
                captureToEncodedP50: LatencyStats.summary(interval.captureToEncoded)?.p50,
                captureToArrivalP95: toArrival.isEmpty ? nil : LatencyStats.percentile(sorted: toArrival, 95),
                captureToDisplayedP50: toDisplayed.isEmpty ? nil : LatencyStats.percentile(sorted: toDisplayed, 50),
                captureToDisplayedP95: toDisplayed.isEmpty ? nil : LatencyStats.percentile(sorted: toDisplayed, 95),
                framesReported: interval.reported,
                framesDisplayed: interval.displayed,
                queuedBytes: queuedBytes,
                clockUncertainty: clock?.uncertaintyMilliseconds,
                keyFrames: interval.keyFrames,
                damage: interval.damage
            )
            if intervals.count < Self.maxIntervals { intervals.append(snapshot) }
            interval = Interval()
            lastSnapshotAt = now
            return snapshot
        }
    }

    func finish(reason: String, clock: ClockSync.Estimate?) -> SessionSummary {
        lock.withLock {
            var final = summary
            final.seconds = MonotonicClock.milliseconds(from: start, to: MonotonicClock.now()) / 1000
            final.megabits = final.seconds > 0 ? Double(final.bytesSent) * 8 / final.seconds / 1_000_000 : nil
            final.megabitsWhileSending = secondsSending > 0 ? Double(final.bytesSent) * 8 / secondsSending / 1_000_000 : nil
            final.captureToEncoded = LatencyStats.summary(captureToEncoded)
            final.captureToArrival = LatencyStats.summary(captureToArrival)
            final.captureToDecoded = LatencyStats.summary(captureToDecoded)
            final.captureToDisplayed = LatencyStats.summary(captureToDisplayed)
            final.arrivalToDecoded = LatencyStats.summary(arrivalToDecoded)
            final.clock = clock
            final.endReason = reason
            final.intervals = intervals
            return final
        }
    }

    private static func append(_ value: Double, to values: inout [Double]) {
        if values.count < maxValues { values.append(value) }
    }
}
