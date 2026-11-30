import Foundation
import Testing
@testable import TwoDisplaysKit
import TestSupport

@Suite("Drop policy (before the encoder)")
struct DropPolicyTests {
    let policy = DropPolicy()

    @Test("Below both limits, the frame is encoded")
    func encode() {
        #expect(policy.decide(framesInEncoder: 0, queuedBytes: 0, megabits: 25) == .encode)
        #expect(policy.decide(framesInEncoder: 2, queuedBytes: 300_000, megabits: 25) == .encode)
    }

    @Test("Too many frames inside the encoder: dropped as encoder busy, before looking at the network")
    func encoderBusy() {
        #expect(policy.decide(framesInEncoder: 3, queuedBytes: 0, megabits: 25) == .drop(.encoderBusy))
        #expect(policy.decide(framesInEncoder: 5, queuedBytes: 10_000_000, megabits: 25) == .drop(.encoderBusy))
    }

    @Test("Too many bytes waiting on the connection: dropped as network backlog")
    func networkBacklog() {
        #expect(policy.decide(framesInEncoder: 0, queuedBytes: 312_501, megabits: 25) == .drop(.networkBacklog))
    }

    @Test("The byte limit is 100 ms at the bitrate, never below 256 KiB")
    func byteLimit() {
        #expect(policy.maxQueuedBytes(megabits: 25) == 312_500)
        #expect(policy.maxQueuedBytes(megabits: 50) == 625_000)
        #expect(policy.maxQueuedBytes(megabits: 8) == 256 * 1024)
        #expect(policy.decide(framesInEncoder: 0, queuedBytes: 200_000, megabits: 8) == .encode)
    }
}

@Suite("Newest decoded frame")
struct LatestFrameTests {
    @Test("A newer frame replaces the waiting one, which is never shown")
    func newestWins() {
        let latest = LatestFrame<Int>()
        #expect(latest.take() == nil)
        #expect(latest.put(1) == nil)
        #expect(latest.put(2) == 1)
        #expect(latest.put(3) == 2)
        #expect(latest.take() == 3)
        #expect(latest.take() == nil)
        #expect(latest.replacedCount == 2)
    }
}

@Suite("One session at a time on the receiver")
struct SessionSlotTests {
    @Test("The first sender gets the screen; the next is refused as busy until it is released")
    func oneAtATime() {
        let slot = SessionSlot()
        #expect(!slot.isTaken)
        #expect(slot.claim() == nil, "o primeiro emissor deve ser aceito")
        #expect(slot.isTaken)
        #expect(slot.claim() == SessionSlot.busyReason)
        slot.release()
        #expect(!slot.isTaken)
        #expect(slot.claim() == nil, "depois do fim da sessão, o próximo deve ser aceito")
    }

    @Test("While the receiver closes, every claim is refused, even with the screen free")
    func closing() {
        let slot = SessionSlot()
        slot.close()
        #expect(slot.claim() == SessionSlot.closedReason)
        #expect(!slot.isTaken)
    }
}

@Suite("Connecting again after a passing failure")
struct ConnectRetryTests {
    final class Attempts: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func next() -> Int { lock.withLock { count += 1; return count } }
        var value: Int { lock.withLock { count } }
    }

    @Test("A passing failure is tried again until it works")
    func untilItWorks() async throws {
        let attempts = Attempts()
        let result = try await ConnectRetry.run(attempts: 4, delay: .milliseconds(1)) { _ -> String in
            if attempts.next() < 3 { throw ConnectionError.network("handshake falhou") }
            return "conectado"
        }
        #expect(result == "conectado")
        #expect(attempts.value == 3)
    }

    @Test("It gives up after the last attempt, with the last error")
    func givesUp() async {
        let attempts = Attempts()
        await #expect(throws: ConnectionError.peerClosed) {
            try await ConnectRetry.run(attempts: 3, delay: .milliseconds(1)) { _ in
                _ = attempts.next()
                throw ConnectionError.peerClosed
            }
        }
        #expect(attempts.value == 3)
    }

    @Test("A refusal by the receiver is an answer: never tried again")
    func refusalStays() async {
        let attempts = Attempts()
        await #expect(throws: SessionError.refused(SessionSlot.busyReason)) {
            try await ConnectRetry.run(attempts: 4, delay: .milliseconds(1)) { _ in
                _ = attempts.next()
                throw SessionError.refused(SessionSlot.busyReason)
            }
        }
        #expect(attempts.value == 1)
        #expect(ConnectRetry.isPassing(SessionError.timeout("x")))
        #expect(!ConnectRetry.isPassing(SessionError.refused("x")))
    }
}

@Suite("Clock offset during a session")
struct ClockTrackerTests {
    /// An exchange `at` ms into the session: one way takes `there`, the other `back`; the
    /// remote clock is `offset` ms ahead.
    func sample(at: Double, there: Double, back: Double, offset: Double = 1000) -> ClockSample {
        let t1 = UInt64(at * 1_000_000)
        let t2 = UInt64((at + there + offset) * 1_000_000)
        let t3 = t2 + 100_000
        let t4 = UInt64((at + there + 0.1 + back) * 1_000_000)
        return ClockSample(t1: t1, t2: t2, t3: t3, t4: t4)
    }

    @Test("The estimate comes from the exchange with the smallest round trip")
    func smallestRoundTrip() throws {
        var tracker = ClockTracker()
        #expect(tracker.estimate == nil)
        tracker.add(sample(at: 1000, there: 50, back: 2))
        tracker.add(sample(at: 1100, there: 1, back: 1))
        tracker.add(sample(at: 1200, there: 2, back: 300))
        let estimate = try #require(tracker.estimate)
        #expect(abs(estimate.offsetMilliseconds - 1000) < 0.01)
        #expect(abs(estimate.uncertaintyMilliseconds - 1) < 0.01)
        #expect(estimate.samples == 3)
    }

    @Test("Exchanges older than the window are dropped")
    func window() throws {
        var tracker = ClockTracker(windowSeconds: 10)
        tracker.add(sample(at: 1000, there: 1, back: 1, offset: 500))
        tracker.add(sample(at: 20_000, there: 5, back: 5, offset: 900))
        let estimate = try #require(tracker.estimate)
        #expect(tracker.samples.count == 1)
        #expect(abs(estimate.offsetMilliseconds - 900) < 0.01)
    }

    @Test("ScreenCaptureKit's mach time converts to the monotonic clock")
    func machTime() {
        let converted = MonotonicClock.nanoseconds(fromMachTime: mach_absolute_time())
        let now = MonotonicClock.now()
        #expect(abs(MonotonicClock.milliseconds(from: converted, to: now)) < 5)
    }
}

@Suite("Video offer (the hellos of the apps)")
struct VideoOfferTests {
    let offer = VideoOffer(codec: .hevc, width: 4096, height: 2304)

    @Test("The Phase 1 encoder becomes a one-strip 4096×2304 HEVC offer at 60 fps")
    func phase1() {
        #expect(VideoOffer(EncoderConfiguration.phase1) == offer)
        #expect(EncoderConfiguration.phase1.input == .yuv420v)
        #expect(EncoderConfiguration.phase1.lowLatency == false)
        #expect(EncoderConfiguration.phase1.megabits == 25)
    }

    @Test("The receiver accepts up to its screen and refuses the rest, saying why")
    func refusal() {
        #expect(offer.refusal(maximum: .iMacRetina4K) == nil)
        #expect(VideoOffer(codec: .hevc, width: 1280, height: 720).refusal(maximum: .iMacRetina4K) == nil)
        #expect(VideoOffer(codec: .hevc, width: 8192, height: 4608).refusal(maximum: .iMacRetina4K)?.contains("passa do máximo") == true)
        #expect(VideoOffer(codec: .hevc, width: 4096, height: 2304, tiles: 2).refusal(maximum: .iMacRetina4K)?.contains("faixas") == true)
        #expect(VideoOffer(codec: .hevc, width: 4095, height: 2304).refusal(maximum: .iMacRetina4K) != nil)
        #expect(VideoOffer(codec: .hevc, width: 0, height: 2304).refusal(maximum: .iMacRetina4K) != nil)
        #expect(VideoOffer(codec: .hevc, width: 4096, height: 2304, frameRate: 120).refusal(maximum: .iMacRetina4K) != nil)
    }

    func frame(codec: VideoCodec = .hevc, tile: UInt8 = 0, tileCount: UInt8 = 1, rect: TileRect) -> VideoFrame {
        VideoFrame(tile: tile, tileCount: tileCount, codec: codec, flags: [], sequence: 1, captureTime: 0, rect: rect, parameterSets: [], nalUnits: Data([0, 0, 0, 1, 0x26]))
    }

    @Test("Only frames of the agreed codec, tiles and size pass")
    func check() throws {
        try offer.check(frame(rect: TileRect(x: 0, y: 0, width: 4096, height: 2304)))
        #expect(throws: SessionError.self) { try offer.check(frame(codec: .h264, rect: TileRect(x: 0, y: 0, width: 4096, height: 2304))) }
        #expect(throws: SessionError.self) { try offer.check(frame(rect: TileRect(x: 0, y: 0, width: 4098, height: 2304))) }
        #expect(throws: SessionError.self) { try offer.check(frame(rect: TileRect(x: 2, y: 0, width: 4096, height: 2304))) }
        #expect(throws: SessionError.self) { try offer.check(frame(rect: TileRect(x: 0, y: 0, width: 2048, height: 2304))) }
        #expect(throws: SessionError.self) { try offer.check(frame(tile: 0, tileCount: 2, rect: TileRect(x: 0, y: 0, width: 2048, height: 2304))) }
    }

    @Test("The hello carries the offer and the refusal; the probes' hello stays without them")
    func helloJSON() throws {
        var hello = Hello.app(.sender)
        hello.video = offer
        let decoded = try Message(frame: Frame.decode(try Message.hello(hello).encoded()))
        #expect(decoded == .hello(hello))

        var refused = Hello.app(.listener)
        refused.refusal = "o iMac já está mostrando outra sessão"
        #expect(try Message(frame: Frame.decode(try Message.hello(refused).encoded())) == .hello(refused))

        let probe = Hello(role: .sender, probeVersion: "teste", osVersion: "macOS fictício", architecture: "arm64", system: nil)
        let payload = try Message.hello(probe).frame().payload
        let text = String(decoding: payload, as: UTF8.self)
        #expect(!text.contains("video") && !text.contains("refusal"))
    }

    @Test("The apps' hello says the version and the architecture")
    func appHello() {
        let hello = Hello.app(.sender)
        #expect(hello.probeVersion == TwoDisplays.version)
        #expect(["arm64", "x86_64"].contains(hello.architecture))
        #expect(hello.system == nil)
    }
}

@Suite("Session statistics")
struct SessionRecorderTests {
    func recorder() -> SessionRecorder {
        let offer = VideoOffer(codec: .hevc, width: 640, height: 360)
        let configuration = CodecSamples.configuration()
        return SessionRecorder(summary: SessionSummary(version: "teste", startedAt: "", offer: offer, encoder: configuration, drop: DropPolicy(), sender: FakeSystem.sender()))
    }

    @Test("The receiver's times come to the sender's clock through the offset")
    func receiverTimes() throws {
        let recorder = recorder()
        let ms: (Double) -> UInt64 = { UInt64($0 * 1_000_000) }
        // The receiver's clock is 5000 ms ahead.
        let arrivals = [
            ReceiverReport.Arrival(sequence: 0, sentAt: ms(100), arrivedAt: ms(5120), decodedAt: ms(5125), displayedAt: ms(5140)),
            ReceiverReport.Arrival(sequence: 1, sentAt: ms(116), arrivedAt: ms(5140), decodedAt: ms(5146), displayedAt: nil),
            ReceiverReport.Arrival(sequence: 2, sentAt: ms(132), arrivedAt: ms(5150), decodedAt: ms(5154), displayedAt: ms(5160)),
        ]
        let decoder = ReceiverReport.DecoderSummary(usingHardware: true, decodeMilliseconds: nil, framesDecoded: 3, errors: [], keyframeRequests: 0)
        let clock = ClockSync.Estimate(offsetMilliseconds: 5000, uncertaintyMilliseconds: 1, samples: 10, referenceTime: 0)
        recorder.received(ReceiverReport(phase: .session, arrivals: arrivals, decoder: decoder), clock: clock)

        let snapshot = recorder.snapshot(queuedBytes: 0, clock: clock)
        #expect(snapshot.framesDisplayed == 2)
        #expect(abs((snapshot.captureToDisplayedP50 ?? 0) - 34) < 0.01)

        let summary = recorder.finish(reason: "teste", clock: clock)
        #expect(summary.framesReported == 3)
        #expect(summary.framesDecoded == 3)
        #expect(summary.framesDisplayed == 2)
        #expect(summary.framesNotDisplayed == 1)
        #expect(summary.usingHardwareDecoder == true)
        let toDisplayed = try #require(summary.captureToDisplayed)
        #expect(abs(toDisplayed.min - 28) < 0.01 && abs(toDisplayed.max - 40) < 0.01)
        let toArrival = try #require(summary.captureToArrival)
        #expect(abs(toArrival.min - 18) < 0.01 && abs(toArrival.max - 24) < 0.01)
        #expect(abs((summary.arrivalToDecoded?.max ?? 0) - 6) < 0.01)
        #expect(summary.endReason == "teste")
    }

    @Test("Without a clock estimate, nothing is converted, but the counts still add up")
    func noClock() {
        let recorder = recorder()
        let arrival = ReceiverReport.Arrival(sequence: 0, sentAt: 1, arrivedAt: 2, decodedAt: 3, displayedAt: 4)
        recorder.received(ReceiverReport(phase: .session, arrivals: [arrival]), clock: nil)
        let summary = recorder.finish(reason: "teste", clock: nil)
        #expect(summary.framesDisplayed == 1)
        #expect(summary.captureToDisplayed == nil)
    }

    @Test("Each snapshot covers only its own interval")
    func intervals() {
        let recorder = recorder()
        recorder.captured()
        recorder.captured()
        recorder.dropped(.networkBacklog)
        recorder.sent(bytes: 1000, captureToEncoded: 20, keyFrame: true)
        let first = recorder.snapshot(queuedBytes: 10, clock: nil)
        #expect(first.framesCaptured == 2 && first.framesSent == 1 && first.framesDropped == 1)
        #expect(first.captureToEncodedP50 == 20)
        #expect(first.keyFrames == 1)
        let second = recorder.snapshot(queuedBytes: 0, clock: nil)
        #expect(second.framesCaptured == 0 && second.framesSent == 0 && second.megabits == 0)
        #expect(second.keyFrames == 0)
        let summary = recorder.finish(reason: "teste", clock: nil)
        #expect(summary.framesDropped == ["networkBacklog": 1])
        #expect(summary.keyFrames == 1)
        #expect(summary.bytesSent == 1000)
    }

    @Test("The summary keeps every interval, with the receiver's frames and the network's part")
    func keepsEveryInterval() throws {
        let recorder = recorder()
        let ms: (Double) -> UInt64 = { UInt64($0 * 1_000_000) }
        let clock = ClockSync.Estimate(offsetMilliseconds: 5000, uncertaintyMilliseconds: 1, samples: 10, referenceTime: 0)
        recorder.captured()
        // Capture → arrival: 20, 24 and 18 ms.
        let arrivals = [
            ReceiverReport.Arrival(sequence: 0, sentAt: ms(100), arrivedAt: ms(5120), decodedAt: ms(5125), displayedAt: ms(5140)),
            ReceiverReport.Arrival(sequence: 1, sentAt: ms(116), arrivedAt: ms(5140), decodedAt: ms(5146), displayedAt: nil),
            ReceiverReport.Arrival(sequence: 2, sentAt: ms(132), arrivedAt: ms(5150), decodedAt: ms(5154), displayedAt: ms(5160)),
        ]
        recorder.received(ReceiverReport(phase: .session, arrivals: arrivals), clock: clock)
        let first = recorder.snapshot(queuedBytes: 0, clock: clock)
        #expect(first.framesReported == 3 && first.framesDisplayed == 2)
        #expect(abs((first.captureToArrivalP95 ?? 0) - 23.6) < 0.01)
        let second = recorder.snapshot(queuedBytes: 0, clock: clock)
        #expect(second.framesReported == 0 && second.captureToArrivalP95 == nil)

        let summary = recorder.finish(reason: "teste", clock: clock)
        let intervals = try #require(summary.intervals)
        #expect(intervals == [first, second])
        #expect(intervals[0].seconds <= intervals[1].seconds)
    }

    @Test("The receiver reports at least twice per second of the log, so no second is left without numbers")
    func reportsTwicePerInterval() {
        let receiver = VideoSessionReceiver.Options()
        let sender = VideoSessionSender.Configuration(encoder: .phase1)
        #expect(receiver.reportInterval * 2 <= sender.snapshotInterval)
    }
}

@Suite("Session report (each second of a summary)")
struct SessionReportTests {
    /// One second ending at `end`.
    func second(_ end: Double, captured: Int = 60, dropped: Int = 0, p50: Double? = 60, p95: Double? = 90, arrival: Double? = 30, reported: Int = 60, displayed: Int = 40) -> SessionSnapshot {
        SessionSnapshot(
            seconds: end, framesCaptured: captured, framesSent: captured - dropped, framesDropped: dropped, megabits: 10,
            captureToEncodedP50: 13, captureToArrivalP95: arrival, captureToDisplayedP50: p50, captureToDisplayedP95: p95,
            framesReported: reported, framesDisplayed: displayed, queuedBytes: 0, clockUncertainty: 1
        )
    }

    func summary(_ intervals: [SessionSnapshot]?) -> SessionSummary {
        var summary = SessionSummary(version: "teste", startedAt: "", offer: VideoOffer(codec: .hevc, width: 640, height: 360), encoder: CodecSamples.configuration(), drop: DropPolicy(), sender: FakeSystem.sender())
        summary.intervals = intervals
        return summary
    }

    /// Ten fictitious seconds: two that stutter in a row (drops and a slow p95), one still second,
    /// one slow second alone, and the rest normal.
    var tenSeconds: [SessionSnapshot] {
        [
            second(1), second(2), second(3),
            second(4, dropped: 5, p50: 70, p95: 300, arrival: 280, reported: 55, displayed: 30),
            second(5, dropped: 10, p50: 120, p95: 400, arrival: 380, reported: 50, displayed: 20),
            second(6),
            second(7, captured: 0, p50: nil, p95: nil, arrival: nil, reported: 0, displayed: 0),
            second(8, p50: 65, p95: 200),
            second(9), second(10),
        ]
    }

    @Test("The most common range and the median of each second's delay, still seconds left out")
    func distributions() throws {
        let report = SessionReport(summary(tenSeconds))
        #expect(report.intervals == 10)
        #expect(report.activeSeconds == 9)

        let p50 = try #require(report.captureToDisplayedP50)
        #expect(p50.seconds == 9)
        #expect(p50.median == 60)
        #expect(p50.mostCommon == SessionReport.Range(lower: 50, upper: 75, seconds: 8))
        #expect(p50.ranges.map(\.seconds) == [0, 8, 0, 1, 0, 0, 0])

        let p95 = try #require(report.captureToDisplayedP95)
        #expect(p95.mostCommon == SessionReport.Range(lower: 75, upper: 100, seconds: 6))
        #expect(p95.ranges.map(\.seconds) == [0, 0, 6, 0, 1, 2, 0])

        let dropped = try #require(report.framesDropped)
        #expect(dropped.mostCommon.label(integer: true) == "0")
        #expect(dropped.ranges.map(\.seconds) == [7, 1, 1, 0, 0])

        let share = try #require(report.displayedShare)
        #expect(abs(share - 330.0 / 525.0) < 0.0001)
    }

    @Test("Stuttering seconds: drops or a p95 above 150 ms; consecutive ones form one run")
    func stutters() throws {
        let report = SessionReport(summary(tenSeconds))
        #expect(report.stutterSeconds == 3)
        #expect(report.stutters == 2)
        let longest = try #require(report.longestStutter)
        #expect(longest == SessionReport.Stutter(start: 3, seconds: 2, framesDropped: 15, worstP95: 400))
        #expect(report.worstSeconds.prefix(3).map(\.worstP95) == [400, 300, 200])
        #expect(report.worstSeconds.prefix(3).map(\.start) == [4, 3, 7])
        #expect(report.worstSeconds.count == 5)
    }

    @Test("A summary from before the per-second log still reads, with nothing per second")
    func olderSummary() throws {
        let report = SessionReport(summary(nil))
        #expect(report.intervals == 0 && report.activeSeconds == 0)
        #expect(report.captureToDisplayedP50 == nil && report.framesDropped == nil && report.displayedShare == nil)
        #expect(report.stutterSeconds == 0 && report.longestStutter == nil && report.worstSeconds.isEmpty)

        // The file of that time has no "intervals" key at all.
        let data = try JSONEncoder().encode(summary(nil))
        #expect(!String(decoding: data, as: UTF8.self).contains("intervals"))
        #expect(try JSONDecoder().decode(SessionSummary.self, from: data).intervals == nil)
    }

    @Test("Range labels for delays and for counts")
    func labels() {
        #expect(SessionReport.Range(lower: nil, upper: 50, seconds: 0).label() == "< 50")
        #expect(SessionReport.Range(lower: 50, upper: 75, seconds: 0).label() == "50–75")
        #expect(SessionReport.Range(lower: 500, upper: nil, seconds: 0).label() == "≥ 500")
        #expect(SessionReport.Range(lower: nil, upper: 1, seconds: 0).label(integer: true) == "0")
        #expect(SessionReport.Range(lower: 1, upper: 6, seconds: 0).label(integer: true) == "1–5")
        #expect(SessionReport.Range(lower: 31, upper: nil, seconds: 0).label(integer: true) == "≥ 31")
    }
}

@Suite("Session summaries on disk")
struct SessionLogTests {
    func temporaryFolder() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("2displays-sessoes-\(UUID().uuidString)", isDirectory: true)
    }

    func summary(_ reason: String) -> SessionSummary {
        var summary = SessionSummary(version: "teste", startedAt: "", offer: VideoOffer(codec: .hevc, width: 640, height: 360), encoder: CodecSamples.configuration(), drop: DropPolicy(), sender: FakeSystem.sender())
        summary.endReason = reason
        summary.intervals = []
        return summary
    }

    @Test("Saved with the date in the name, read back the same; the same second never overwrites")
    func saveAndLoad() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let date = try #require(Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 2, minute: 42, second: 32)))

        let first = try SessionLog.save(summary("primeira"), in: folder, at: date)
        let second = try SessionLog.save(summary("segunda"), in: folder, at: date)
        #expect(first.lastPathComponent == "sessao-20261130-024232.json")
        #expect(second.lastPathComponent == "sessao-20261130-024232-2.json")
        #expect(try SessionLog.load(first) == summary("primeira"))
        #expect(try SessionLog.load(second).endReason == "segunda")
    }

    @Test("The latest summary is the last one written; other files are ignored")
    func latest() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(SessionLog.latest(in: folder) == nil)

        let older = try SessionLog.save(summary("antiga"), in: folder, at: Date(timeIntervalSince1970: 1_800_000_000))
        let newer = try SessionLog.save(summary("nova"), in: folder, at: Date(timeIntervalSince1970: 1_700_000_000))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_000)], ofItemAtPath: older.path)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 2_000)], ofItemAtPath: newer.path)
        try Data("{}".utf8).write(to: folder.appendingPathComponent("outra-coisa.json"))
        #expect(SessionLog.latest(in: folder)?.lastPathComponent == newer.lastPathComponent)
    }
}
