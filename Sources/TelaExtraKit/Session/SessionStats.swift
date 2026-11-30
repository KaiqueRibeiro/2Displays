import CoreVideo
import Foundation

/// A captured frame, with the time it reached the screen being captured (sender clock).
public struct CapturedFrame: @unchecked Sendable {
    public var buffer: CVPixelBuffer
    public var captureTime: UInt64

    public init(buffer: CVPixelBuffer, captureTime: UInt64) {
        self.buffer = buffer
        self.captureTime = captureTime
    }
}

/// Where the sender's frames come from: ScreenCaptureKit in the app, synthetic frames in the tests.
public protocol VideoFrameSource: AnyObject, Sendable {
    /// Starts delivering frames, one at a time, on the source's own queue.
    func start(_ handler: @escaping @Sendable (CapturedFrame) -> Void) async throws
    /// Stops delivering. Calling it twice is harmless.
    func stop() async
}

/// One interval of a session (one second), for the sender's window.
public struct SessionSnapshot: Codable, Equatable, Sendable {
    /// Since the start of the session.
    public var seconds: Double
    public var framesCaptured: Int
    public var framesSent: Int
    public var framesDropped: Int
    public var megabits: Double
    /// From capture to the frame out of the encoder (ms).
    public var captureToEncodedP50: Double?
    /// From capture to the frame on the iMac's screen (ms), for the frames reported in the interval.
    public var captureToDisplayedP50: Double?
    public var captureToDisplayedP95: Double?
    public var framesDisplayed: Int
    public var queuedBytes: Int
    public var clockUncertainty: Double?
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
}

/// Collects a session's numbers from the capture, the encoder and the receiver's reports.
/// Thread-safe: called from the source's queue, VideoToolbox's thread and the connection's queue.
final class SessionRecorder: @unchecked Sendable {
    /// Per-frame values kept for the summary (about 4.6 hours at 60 fps).
    static let maxValues = 1_000_000

    private struct Interval {
        var captured = 0
        var sent = 0
        var dropped = 0
        var bytes = 0
        var captureToEncoded: [Double] = []
        var captureToDisplayed: [Double] = []
        var displayed = 0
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
            if keyFrame { summary.keyFrames += 1 }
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
                if let decodedAt = arrival.decodedAt {
                    Self.append(MonotonicClock.milliseconds(from: arrival.arrivedAt, to: decodedAt), to: &arrivalToDecoded)
                    if arrival.displayedAt == nil { summary.framesNotDisplayed += 1 }
                }
                if arrival.displayedAt != nil {
                    summary.framesDisplayed += 1
                    interval.displayed += 1
                }
                guard let offset = clock?.offsetMilliseconds else { continue }
                Self.append(MonotonicClock.milliseconds(from: arrival.sentAt, to: arrival.arrivedAt) - offset, to: &captureToArrival)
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
            let snapshot = SessionSnapshot(
                seconds: MonotonicClock.milliseconds(from: start, to: now) / 1000,
                framesCaptured: interval.captured,
                framesSent: interval.sent,
                framesDropped: interval.dropped,
                megabits: Double(interval.bytes) * 8 / elapsed / 1_000_000,
                captureToEncodedP50: LatencyStats.summary(interval.captureToEncoded)?.p50,
                captureToDisplayedP50: toDisplayed.isEmpty ? nil : LatencyStats.percentile(sorted: toDisplayed, 50),
                captureToDisplayedP95: toDisplayed.isEmpty ? nil : LatencyStats.percentile(sorted: toDisplayed, 95),
                framesDisplayed: interval.displayed,
                queuedBytes: queuedBytes,
                clockUncertainty: clock?.uncertaintyMilliseconds
            )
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
            return final
        }
    }

    private static func append(_ value: Double, to values: inout [Double]) {
        if values.count < maxValues { values.append(value) }
    }
}
