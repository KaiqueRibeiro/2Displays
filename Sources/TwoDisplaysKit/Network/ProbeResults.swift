import Foundation

/// How long and how hard each measurement runs. The defaults are the ones of issue #2.
public struct NetworkProbeConfiguration: Codable, Equatable, Sendable {
    public var pingSeconds: Double = 60
    public var pingRate: Double = 60
    public var throughputSeconds: Double = 10
    public var throughputChunkBytes: Int = 256 * 1024
    /// Bytes handed to the stack and not yet sent, at most (keeps the queue in the socket).
    public var throughputWindowBytes: Int = 4 * 1024 * 1024
    public var videoSeconds: Double = 20
    public var videoMegabits: [Double] = [25, 50]
    public var videoFrameRate: Double = 60
    /// Pings sent during the video load, to see the round trip under load.
    public var videoPingRate: Double = 10
    /// Unloaded pings before and after each video run, for the clock offset.
    public var clockBurstSeconds: Double = 1
    public var spikeThresholdMilliseconds: Double = 20
    /// Seconds without any reply while a reply is due: the link is considered down.
    public var responseTimeout: Double = 5

    public init() {}

    public static let standard = NetworkProbeConfiguration()

    /// Bytes per message on the wire (header included) for a bitrate and a frame rate.
    public static func frameBytes(megabits: Double, frameRate: Double) -> Int {
        Int((megabits * 1_000_000 / 8 / frameRate).rounded())
    }
}

public struct PingResult: Codable, Equatable, Sendable {
    public var seconds: Double
    public var rate: Double
    public var sent: Int
    public var answered: Int
    public var unanswered: Int
    public var roundTrip: LatencySummary?
    public var histogram: Histogram
    public var spikes: SpikeReport
    public var clock: ClockSync.Estimate?
}

public struct ThroughputResult: Codable, Equatable, Sendable {
    public var seconds: Double
    public var bytesSent: Int
    /// Rate at which the stack accepted the bytes (bounded by the window).
    public var senderMegabits: Double
    public var bytesReceived: Int
    /// Rate measured on the listener, between the first and the last arrival.
    public var receiverMegabits: Double?
}

public struct VideoResult: Codable, Equatable, Sendable {
    public var targetMegabits: Double
    public var frameRate: Double
    public var frameBytes: Int
    public var seconds: Double
    public var framesSent: Int
    public var framesReceived: Int
    /// From the start of sending to the arrival of the last byte, on one clock (ms).
    public var oneWayDelay: LatencySummary?
    /// Time between consecutive arrivals (ms); ideally 1000 / frameRate.
    public var arrivalInterval: LatencySummary?
    /// Time between consecutive sends on the sender (ms), to tell the sender's timer from the network.
    public var sendInterval: LatencySummary?
    /// 99th percentile of |arrival interval − frame period| (ms).
    public var arrivalJitterP99: Double?
    /// Frames whose one-way delay passed `lateThresholdMilliseconds` (two frame periods).
    public var lateFrames: Int?
    public var lateThresholdMilliseconds: Double
    public var roundTripUnderLoad: LatencySummary?
    public var maxBytesInFlight: Int
    public var receiverMegabits: Double?
    public var clockBefore: ClockSync.Estimate?
    public var clockAfter: ClockSync.Estimate?
}

public struct NetworkProbeReport: Codable, Equatable, Sendable {
    public var probeVersion: String
    public var startedAt: String
    public var configuration: NetworkProbeConfiguration
    public var sender: Hello
    public var receiver: Hello?
    public var path: PathInfo?
    /// "TLS 1.2 · 0xCCAC" with `--tls` (#18); nil on plain TCP and in the reports written before.
    public var tls: String?
    public var ping: PingResult?
    public var throughput: ThroughputResult?
    public var video: [VideoResult] = []
    public var error: String?
    public var failedPhase: String?
    /// At the failure: seconds since the last message from the listener.
    public var secondsSinceLastReply: Double?

    public var passed: Bool { error == nil }
}
