import Foundation

/// The listener side of the live stream (`decode --listen`): answers pings, decodes every frame as
/// it arrives and, at the last one, reports the arrival and decode times.
///
/// It decodes every frame (a P-frame depends on the previous one) and, when it cannot, asks for a
/// key frame and skips until one comes.
public final class StreamReceiver: @unchecked Sendable {
    public struct Options: Sendable {
        public var requireHardware: Bool
        public var format: DecodedFormat
        /// For the tests: asks for a key frame right after decoding this sequence.
        public var requestKeyframeAfter: UInt32?

        public init(requireHardware: Bool = true, format: DecodedFormat = .nv12, requestKeyframeAfter: UInt32? = nil) {
            self.requireHardware = requireHardware
            self.format = format
            self.requestKeyframeAfter = requestKeyframeAfter
        }
    }

    public struct Summary: Sendable {
        public var greeted = false
        public var path: PathInfo?
        public var error: ConnectionError?
        public var report: ReceiverReport?
    }

    private let connection: MessageConnection
    private let makeHello: @Sendable () -> Hello
    private let options: Options
    private let onDecoded: (@Sendable (VideoFrame, DecodedFrame) -> Void)?
    private let decodeQueue = DispatchQueue(label: "local.telaextra.decode", qos: .userInteractive)

    // Touched only on the connection's queue.
    private var summary = Summary()

    // Touched only on `decodeQueue`.
    private var decoders: [UInt8: VideoDecoder] = [:]
    private var waitingForKeyFrame: Set<UInt8> = []
    private var report = ReceiverReport(phase: .liveVideo)
    private var decodeTimes: [Double] = []
    private var errors: [String] = []
    private var keyframeRequests = 0
    private var framesDecoded = 0
    private var lastTiles = 0
    private var usingHardware: Bool?
    private var lastReport: ReceiverReport?

    public init(connection: MessageConnection, options: Options = .init(), hello: @escaping @Sendable () -> Hello, onDecoded: (@Sendable (VideoFrame, DecodedFrame) -> Void)? = nil) {
        self.connection = connection
        self.options = options
        makeHello = hello
        self.onDecoded = onDecoded
    }

    public func run(onEnd: @escaping @Sendable (Summary) -> Void) {
        connection.start { [self] event in
            switch event {
            case .ready(let path):
                summary.path = path
            case .message(.hello, _):
                summary.greeted = true
                connection.send(.hello(makeHello()))
            case .message(.ping(let ping), let arrivedAt):
                connection.send(.pong(Pong(sequence: ping.sequence, pingSentAt: ping.sentAt, receivedAt: arrivedAt, sentAt: MonotonicClock.now())))
            case .message(.videoFrame(let frame), let arrivedAt):
                decodeQueue.async { self.process(frame, arrivedAt: arrivedAt) }
            case .message:
                break
            case .closed(let error):
                var ended = summary
                ended.error = error
                let closing = ended
                // After the frames still waiting to be decoded.
                decodeQueue.async {
                    var final = closing
                    final.report = self.lastReport
                    onEnd(final)
                }
            }
        }
    }

    public func cancel() {
        connection.cancel()
    }

    // MARK: - On the decode queue

    private func process(_ frame: VideoFrame, arrivedAt: UInt64) {
        let size = frame.nalUnits.count + frame.parameterSets.reduce(0) { $0 + $1.count }
        if report.firstArrivalAt == nil {
            report.firstArrivalAt = arrivedAt
            report.firstMessageBytes = size
        }
        report.messages += 1
        report.bytes += size
        report.lastArrivalAt = arrivedAt
        var arrival = ReceiverReport.Arrival(sequence: frame.sequence, sentAt: frame.captureTime, arrivedAt: arrivedAt, tile: frame.tile)

        do {
            if waitingForKeyFrame.contains(frame.tile) && !frame.isKeyFrame {
                // Without its reference this frame would decode into garbage.
            } else {
                let decoder = try decoder(for: frame)
                let decoded = try decoder.decode(frame)
                waitingForKeyFrame.remove(frame.tile)
                arrival.decodedAt = decoded.decodedAt
                decodeTimes.append(decoded.decodeMilliseconds)
                framesDecoded += 1
                onDecoded?(frame, decoded)
                if frame.tile == 0, frame.sequence == options.requestKeyframeAfter {
                    requestKeyFrame(after: frame.sequence)
                }
            }
        } catch {
            if errors.count < 20 { errors.append("quadro \(frame.sequence), faixa \(frame.tile): \(error)") }
            if !waitingForKeyFrame.contains(frame.tile) {
                waitingForKeyFrame.insert(frame.tile)
                requestKeyFrame(after: frame.sequence)
            }
        }
        report.arrivals.append(arrival)

        if frame.flags.contains(.last) {
            lastTiles += 1
            if lastTiles >= Int(frame.tileCount) { finishRun() }
        }
    }

    private func decoder(for frame: VideoFrame) throws -> VideoDecoder {
        if let decoder = decoders[frame.tile] { return decoder }
        guard frame.isKeyFrame, !frame.parameterSets.isEmpty else {
            throw CodecError.malformedFrame("sem decodificador ainda e o quadro não é keyframe")
        }
        let decoder = try VideoDecoder(codec: frame.codec, parameterSets: frame.parameterSets, requireHardware: options.requireHardware, format: options.format)
        decoders[frame.tile] = decoder
        usingHardware = decoder.usingHardware
        return decoder
    }

    private func requestKeyFrame(after sequence: UInt32) {
        keyframeRequests += 1
        connection.send(.keyframeRequest(KeyframeRequest(lastDecoded: sequence)))
    }

    private func finishRun() {
        report.decoder = ReceiverReport.DecoderSummary(
            usingHardware: usingHardware,
            decodeMilliseconds: LatencyStats.summary(decodeTimes),
            framesDecoded: framesDecoded,
            errors: errors,
            keyframeRequests: keyframeRequests
        )
        connection.send(.stats(report))
        lastReport = report
        report = ReceiverReport(phase: .liveVideo)
        decodeTimes = []
        errors = []
        keyframeRequests = 0
        framesDecoded = 0
        lastTiles = 0
    }
}
