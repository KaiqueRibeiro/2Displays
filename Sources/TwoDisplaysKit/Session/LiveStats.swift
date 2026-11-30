import Foundation

/// Samples of the last few seconds, for the iMac's overlay (#11): the last second's average and
/// count, and the highest sample of the last five seconds, so the Wi-Fi spikes show.
public final class StatsWindow: @unchecked Sendable {
    public static let spanSeconds = 5.0

    private let now: @Sendable () -> Double
    private let lock = NSLock()
    private var samples: [(time: Double, value: Double)] = []

    /// - Parameter now: seconds of a monotonic clock (the tests pass their own).
    public init(now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    /// One sample (a decode time) or, with the default, one event (a frame).
    public func add(_ value: Double = 1) {
        lock.withLock {
            let time = now()
            samples.append((time, value))
            prune(before: time - Self.spanSeconds)
        }
    }

    /// How many samples came in the last second (a frame rate when each one is a frame).
    public var lastSecondCount: Int {
        lock.withLock {
            let start = now() - 1
            return samples.reduce(0) { $0 + ($1.time > start ? 1 : 0) }
        }
    }

    /// The average of the last second, or nil with no sample.
    public var lastSecondAverage: Double? {
        lock.withLock {
            let start = now() - 1
            let values = samples.filter { $0.time > start }.map(\.value)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
    }

    /// The highest sample of the last five seconds, or nil with no sample.
    public var spanMaximum: Double? {
        lock.withLock {
            let start = now() - Self.spanSeconds
            return samples.filter { $0.time > start }.map(\.value).max()
        }
    }

    private func prune(before start: Double) {
        if let first = samples.firstIndex(where: { $0.time > start }) {
            samples.removeFirst(first)
        } else {
            samples.removeAll()
        }
    }
}

/// What the overlay shows: the sender's last seconds (its per-second message) and what the iMac
/// measured itself. Plain numbers: no names, no addresses.
public struct OverlayStats: Equatable, Sendable {
    /// The sender's last five seconds, oldest first (empty until the first one arrives).
    public var sender: [SenderStats] = []
    public var receivedFPS = 0
    public var decodedFPS = 0
    public var displayedFPS = 0
    public var decodeMilliseconds: Double?
    public var decodeMaxMilliseconds: Double?

    public init(sender: [SenderStats] = [], receivedFPS: Int = 0, decodedFPS: Int = 0, displayedFPS: Int = 0, decodeMilliseconds: Double? = nil, decodeMaxMilliseconds: Double? = nil) {
        self.sender = sender
        self.receivedFPS = receivedFPS
        self.decodedFPS = decodedFPS
        self.displayedFPS = displayedFPS
        self.decodeMilliseconds = decodeMilliseconds
        self.decodeMaxMilliseconds = decodeMaxMilliseconds
    }
}

/// The overlay's lines, in Portuguese (decimal comma, like the sender's window): each one the last
/// second, and "máx" the highest of the last 5 s. "—" where there is no number yet.
public enum OverlayText {
    public static let title = "2Displays · estatísticas (S esconde)"

    public static func lines(_ stats: OverlayStats) -> [String] {
        let last = stats.sender.last?.snapshot
        let span = stats.sender.map(\.snapshot)
        func maxOf(_ values: [Double?]) -> Double? { values.compactMap { $0 }.max() }
        /// Below 10 ms with one decimal (decoding takes a few), above in whole milliseconds.
        func ms(_ value: Double?) -> String {
            guard let value else { return "—" }
            return decimal(value, digits: value < 10 ? 1 : 0) + " ms"
        }
        func count(_ value: Int?) -> String { value.map(String.init) ?? "—" }
        func sum(_ value: (SessionSnapshot) -> Int) -> String { span.isEmpty ? "—" : String(span.reduce(0) { $0 + value($1) }) }

        var lines = [
            title,
            "Quadros/s   capturados \(count(last?.framesCaptured)) · enviados \(count(last?.framesSent)) · recebidos \(stats.receivedFPS) · decodificados \(stats.decodedFPS) · na tela \(stats.displayedFPS)",
            "Bitrate     " + (last.map { decimal($0.megabits, digits: 1) + " Mbps" } ?? "—") + " · máx " + (maxOf(span.map(\.megabits)).map { decimal($0, digits: 1) } ?? "—"),
            "Codificar   \(ms(last?.captureToEncodedP50)) · máx \(ms(maxOf(span.map(\.captureToEncodedP50))))",
            "Decodificar \(ms(stats.decodeMilliseconds)) · máx \(ms(stats.decodeMaxMilliseconds))",
            "Até chegar  p95 \(ms(last?.captureToArrivalP95)) · máx \(ms(maxOf(span.map(\.captureToArrivalP95))))",
            "Até a tela  p50 \(ms(last?.captureToDisplayedP50)) · p95 \(ms(last?.captureToDisplayedP95)) · máx \(ms(maxOf(span.map(\.captureToDisplayedP95))))",
            "Descartes   \(count(last?.framesDropped)) · em 5 s \(sum(\.framesDropped)) · keyframes em 5 s \(sum { $0.keyFrames ?? 0 })",
        ]
        if let interface = stats.sender.last?.interface {
            lines.append("Rede        \(interface)")
        }
        return lines
    }

    static func decimal(_ value: Double, digits: Int) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "pt_BR"), value)
    }
}
