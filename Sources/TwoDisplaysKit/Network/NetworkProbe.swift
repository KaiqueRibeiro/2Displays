import Foundation

/// The sender side of the network probe: runs the measurements of issue #2 over one connection.
///
/// 1. ping at 60 Hz (round trip, spikes, clock offset);
/// 2. saturated throughput, sender → listener;
/// 3. simulated video at 60 messages per second, for each bitrate, with the one-way delay.
public struct NetworkProbe: Sendable {
    public var configuration: NetworkProbeConfiguration

    public init(configuration: NetworkProbeConfiguration = .standard) {
        self.configuration = configuration
    }

    enum Phase: String {
        case connect = "conexão"
        case hello = "apresentação"
        case ping
        case throughput = "vazão"
        case video = "vídeo"
    }

    struct PhaseError: Error {
        var phase: Phase
        var error: ConnectionError
    }

    /// Runs everything and always returns a report; a failure ends the run and is described in it.
    public func run(connection: MessageConnection, sender: Hello, progress: @escaping @Sendable (String) -> Void = { _ in }) async -> NetworkProbeReport {
        let inbox = ProbeInbox()
        connection.start { inbox.record($0) }
        defer { connection.cancel() }

        var report = NetworkProbeReport(
            probeVersion: sender.probeVersion,
            startedAt: ISO8601DateFormatter().string(from: Date()),
            configuration: configuration,
            sender: sender
        )
        var phase = Phase.connect
        do {
            report.path = try await inbox.wait("a conexão", timeout: 10, inactivity: false) { $0.path }
            report.tls = connection.negotiatedTLS.map { MeasurementKey.describe(version: $0.version, cipherSuite: $0.cipherSuite) }
            phase = .hello
            connection.send(.hello(sender))
            report.receiver = try await inbox.wait("a apresentação do outro lado", timeout: configuration.responseTimeout) { $0.hello }

            if configuration.pingSeconds > 0 {
                phase = .ping
                progress("Ping a \(Int(configuration.pingRate)) Hz por \(Self.seconds(configuration.pingSeconds))…")
                report.ping = try await ping(connection, inbox)
            }
            if configuration.throughputSeconds > 0 {
                phase = .throughput
                progress("Vazão saturada por \(Self.seconds(configuration.throughputSeconds))…")
                report.throughput = try await throughput(connection, inbox)
            }
            for megabits in configuration.videoMegabits where configuration.videoSeconds > 0 {
                phase = .video
                progress("Vídeo simulado a \(Self.number(megabits)) Mbps por \(Self.seconds(configuration.videoSeconds))…")
                report.video.append(try await video(megabits: megabits, connection, inbox))
            }
        } catch {
            let connectionError: ConnectionError
            switch error {
            case let failure as ConnectionError: connectionError = failure
            case is CancellationError: connectionError = .timeout("interrompido")
            default: connectionError = .network(String(describing: error))
            }
            report.error = connectionError.description
            report.failedPhase = phase.rawValue
            report.secondsSinceLastReply = inbox.secondsSinceLastEvent()
        }
        return report
    }

    // MARK: - Measurements

    private func ping(_ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> PingResult {
        let count = Int(configuration.pingSeconds * configuration.pingRate)
        let start = MonotonicClock.now()
        _ = inbox.takePongs()
        let sent = try await sendPings(count: count, rate: configuration.pingRate, connection, inbox)
        try await waitForPongs(sent, inbox)
        return ProbeAnalysis.ping(
            sent: sent,
            pongs: inbox.takePongs(),
            phaseStart: start,
            seconds: configuration.pingSeconds,
            rate: configuration.pingRate,
            spikeThreshold: configuration.spikeThresholdMilliseconds
        )
    }

    private func throughput(_ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> ThroughputResult {
        let chunkPayload = configuration.throughputChunkBytes - Wire.headerSize
        let start = MonotonicClock.now()
        let duration = UInt64(configuration.throughputSeconds * 1_000_000_000)
        var sequence: UInt32 = 0
        var bytesSent = 0
        var stuckSince: UInt64?

        while MonotonicClock.now() &- start < duration {
            try inbox.checkOpen()
            if connection.bytesInFlight >= configuration.throughputWindowBytes {
                // The window is full: the network is the limit. A window that never drains is a dead link.
                let now = MonotonicClock.now()
                if let since = stuckSince, MonotonicClock.milliseconds(from: since, to: now) > configuration.responseTimeout * 1000 {
                    throw ConnectionError.timeout("o envio parou por \(Self.seconds(configuration.responseTimeout))")
                }
                stuckSince = stuckSince ?? now
                try await Task.sleep(for: .milliseconds(1))
                continue
            }
            stuckSince = nil
            let data = ProbeData(phase: .throughput, sequence: sequence, sentAt: MonotonicClock.now(), isLast: false, totalPayload: chunkPayload)
            connection.send(.probeData(data))
            bytesSent += configuration.throughputChunkBytes
            sequence &+= 1
        }
        // The end marker goes behind the data, so the listener reports after receiving everything.
        connection.send(.probeData(ProbeData(phase: .throughput, sequence: sequence, sentAt: MonotonicClock.now(), isLast: true, paddingCount: 0)))
        let sendEnd = try await waitUntilSent(connection, inbox)
        let report = try await inbox.wait("o relatório da vazão", timeout: configuration.responseTimeout + 30) { $0.report(for: .throughput) }
        return ProbeAnalysis.throughput(
            seconds: configuration.throughputSeconds,
            bytesSent: bytesSent,
            sendNanoseconds: MonotonicClock.milliseconds(from: start, to: sendEnd) * 1_000_000,
            report: report
        )
    }

    private func video(megabits: Double, _ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> VideoResult {
        let frameRate = configuration.videoFrameRate
        let frameBytes = NetworkProbeConfiguration.frameBytes(megabits: megabits, frameRate: frameRate)
        let frames = Int(configuration.videoSeconds * frameRate)
        let pingEvery = max(1, Int((frameRate / max(configuration.videoPingRate, 0.001)).rounded()))

        let clockBefore = try await clockBurst(connection, inbox)
        _ = inbox.takePongs()

        var sendTimes: [UInt64] = []
        sendTimes.reserveCapacity(frames)
        var maxInFlight = 0
        var pingsSent = 0
        let startInstant = ContinuousClock.now
        let period = Duration.seconds(1 / frameRate)
        for index in 0..<frames {
            try await Self.sleep(until: startInstant + period * index)
            try inbox.checkOpen()
            if pingsSent > inbox.pongCount {
                try inbox.checkResponsive(timeout: configuration.responseTimeout)
            }
            let sentAt = MonotonicClock.now()
            let data = ProbeData(phase: .video, sequence: UInt32(index), sentAt: sentAt, isLast: index == frames - 1, totalPayload: frameBytes - Wire.headerSize)
            connection.send(.probeData(data))
            sendTimes.append(sentAt)
            maxInFlight = max(maxInFlight, connection.bytesInFlight)
            if index % pingEvery == 0 && index != frames - 1 {
                connection.send(.ping(Ping(sequence: UInt32(pingsSent), sentAt: MonotonicClock.now())))
                pingsSent += 1
            }
        }
        let report = try await inbox.wait("o relatório do vídeo", timeout: configuration.responseTimeout) { $0.report(for: .video) }
        try await waitForPongs(pingsSent, inbox)
        let pongsUnderLoad = inbox.takePongs()
        let clockAfter = try await clockBurst(connection, inbox)

        return ProbeAnalysis.video(.init(
            targetMegabits: megabits,
            frameRate: frameRate,
            frameBytes: frameBytes,
            seconds: configuration.videoSeconds,
            sendTimes: sendTimes,
            report: report,
            clockBefore: clockBefore,
            clockAfter: clockAfter,
            pongsUnderLoad: pongsUnderLoad,
            maxBytesInFlight: maxInFlight
        ))
    }

    // MARK: - Helpers

    /// Unloaded pings for the clock offset only. Also used by the live video stream.
    func clockBurst(_ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> ClockSync.Estimate? {
        guard configuration.clockBurstSeconds > 0 else { return nil }
        _ = inbox.takePongs()
        let count = max(1, Int(configuration.clockBurstSeconds * configuration.pingRate))
        let sent = try await sendPings(count: count, rate: configuration.pingRate, connection, inbox)
        try await waitForPongs(sent, inbox)
        var clock = ClockSync()
        inbox.takePongs().forEach { clock.add($0.sample) }
        return clock.estimate
    }

    /// Sends `count` pings at `rate`, on an absolute schedule so the timer does not drift.
    func sendPings(count: Int, rate: Double, _ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> Int {
        let startInstant = ContinuousClock.now
        let interval = Duration.seconds(1 / rate)
        for index in 0..<count {
            try await Self.sleep(until: startInstant + interval * index)
            try inbox.checkOpen()
            if index > inbox.pongCount {
                try inbox.checkResponsive(timeout: configuration.responseTimeout)
            }
            connection.send(.ping(Ping(sequence: UInt32(index), sentAt: MonotonicClock.now())))
        }
        return count
    }

    func waitForPongs(_ count: Int, _ inbox: ProbeInbox) async throws {
        _ = try await inbox.wait("os pongs", timeout: configuration.responseTimeout) { $0.pongs.count >= count ? true : nil }
    }

    /// Waits until the stack took every byte and returns that time.
    private func waitUntilSent(_ connection: MessageConnection, _ inbox: ProbeInbox) async throws -> UInt64 {
        let start = MonotonicClock.now()
        while connection.bytesInFlight > 0 {
            try inbox.checkOpen()
            if MonotonicClock.milliseconds(from: start, to: MonotonicClock.now()) > (configuration.responseTimeout + 30) * 1000 {
                throw ConnectionError.timeout("o envio não terminou")
            }
            try await Task.sleep(for: .milliseconds(1))
        }
        return MonotonicClock.now()
    }

    static func sleep(until instant: ContinuousClock.Instant) async throws {
        if instant > .now {
            try await Task.sleep(until: instant, tolerance: .microseconds(200), clock: .continuous)
        } else {
            try Task.checkCancellation()
        }
    }

    static func seconds(_ value: Double) -> String {
        "\(number(value)) s"
    }

    static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}

/// What arrived from the listener, written by the connection's queue and read by the probe.
final class ProbeInbox: @unchecked Sendable {
    struct State {
        var path: PathInfo?
        var hello: Hello?
        var pongs: [ProbeAnalysis.ReceivedPong] = []
        var reports: [ReceiverReport] = []
        var keyframeRequests = 0
        var closed: ConnectionError??
        var lastEventAt = MonotonicClock.now()

        /// Takes the report of a phase out of the inbox.
        mutating func report(for phase: ProbePhase) -> ReceiverReport? {
            guard let index = reports.firstIndex(where: { $0.phase == phase }) else { return nil }
            return reports.remove(at: index)
        }
    }

    private let lock = NSLock()
    private var state = State()

    func record(_ event: ConnectionEvent) {
        lock.withLock {
            state.lastEventAt = MonotonicClock.now()
            switch event {
            case .ready(let path):
                state.path = path
            case .message(.hello(let hello), _):
                state.hello = hello
            case .message(.pong(let pong), let arrivedAt):
                state.pongs.append(.init(pong: pong, receivedAt: arrivedAt))
            case .message(.stats(let report), _):
                state.reports.append(report)
            case .message(.keyframeRequest, _):
                state.keyframeRequests += 1
            case .message:
                break
            case .closed(let error):
                state.closed = .some(error ?? .peerClosed)
            }
        }
    }

    var pongCount: Int { lock.withLock { state.pongs.count } }

    /// Key frame requests received since the last call.
    func takeKeyframeRequests() -> Int {
        lock.withLock {
            defer { state.keyframeRequests = 0 }
            return state.keyframeRequests
        }
    }

    func takePongs() -> [ProbeAnalysis.ReceivedPong] {
        lock.withLock {
            defer { state.pongs.removeAll() }
            return state.pongs
        }
    }

    func checkOpen() throws {
        if let closed = lock.withLock({ state.closed }) {
            throw closed ?? ConnectionError.peerClosed
        }
    }

    /// Throws when nothing arrived for `timeout` seconds while a reply is due.
    func checkResponsive(timeout: Double) throws {
        if secondsSinceLastEvent() > timeout {
            throw ConnectionError.timeout("nada chegou do outro lado em \(NetworkProbe.seconds(timeout))")
        }
    }

    func secondsSinceLastEvent() -> Double {
        let last = lock.withLock { state.lastEventAt }
        return MonotonicClock.milliseconds(from: last, to: MonotonicClock.now()) / 1000
    }

    /// What `take` finds now, without waiting.
    func take<T>(_ take: (inout State) -> T?) -> T? {
        lock.withLock { take(&state) }
    }

    /// Polls until `take` returns a value.
    /// - Parameter inactivity: true: the timeout counts from the last event (or the start of the wait,
    ///   whichever is later), so a slow but moving link is not a failure. false: absolute timeout.
    func wait<T>(_ what: String, timeout: Double, inactivity: Bool = true, _ take: (inout State) -> T?) async throws -> T {
        let start = MonotonicClock.now()
        while true {
            let (value, closed, lastEvent) = lock.withLock { () -> (T?, ConnectionError??, UInt64) in
                (take(&state), state.closed, state.lastEventAt)
            }
            if let value { return value }
            if let closed { throw closed ?? ConnectionError.peerClosed }
            let now = MonotonicClock.now()
            let reference = inactivity && Int64(bitPattern: lastEvent &- start) > 0 ? lastEvent : start
            if MonotonicClock.milliseconds(from: reference, to: now) > timeout * 1000 {
                throw ConnectionError.timeout(what)
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }
}
