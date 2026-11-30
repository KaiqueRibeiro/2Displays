import CoreVideo
import Foundation

/// What `2displays-probe encode` measured for one configuration.
public struct EncodeResult: Codable, Equatable, Sendable {
    public var label: String
    public var configuration: EncoderConfiguration
    public var tiles: Int
    public var frames: Int
    public var scrollFrames: Int
    public var encoders: [EncoderInfo]
    /// From the SPS of the first key frame, per tile.
    public var profiles: [StreamProfile]
    /// From capture to the last tile out of its encoder (ms).
    public var encodeMilliseconds: LatencySummary?
    /// Frames over the elapsed time, with frames offered at the target rate without waiting.
    public var sustainedFrameRate: Double?
    /// Frames handed to the encoder late, because too many were still inside it.
    public var lateFrames: Int
    /// Most frames inside the encoder at the same time.
    public var maxInFlight: Int = 0
    public var keyFrames: Int
    public var megabits: Double?
    public var scrollingMegabits: Double?
    public var stillMegabits: Double?
    public var noReordering: Bool
    public var files: [String]
    public var error: String?

    /// A configuration that could not even start.
    public static func failure(_ configuration: EncoderConfiguration, tiles: Int, error: String) -> EncodeResult {
        EncodeResult(label: configuration.label, configuration: configuration, tiles: tiles, frames: 0, scrollFrames: 0, encoders: [], profiles: [], lateFrames: 0, keyFrames: 0, noReordering: true, files: [], error: error)
    }
}

/// What `2displays-probe decode` measured for one stream (one file per tile).
public struct DecodeResult: Codable, Equatable, Sendable {
    public var files: [String]
    public var codec: VideoCodec?
    public var tiles: Int
    public var format: DecodedFormat
    public var requireHardware: Bool
    public var usingHardware: Bool?
    public var profiles: [StreamProfile]
    public var frames: Int
    public var framesDecoded: Int
    /// All tiles of a frame, one after the other (ms).
    public var decodeMilliseconds: LatencySummary?
    /// Frames still decoding when the next one was due (at the frame rate).
    public var missedDeadlines: Int
    public var errors: [String]

    /// Files that could not even be read.
    public static func failure(files: [String], tiles: Int, requireHardware: Bool, error: String) -> DecodeResult {
        DecodeResult(files: files, tiles: tiles, format: .nv12, requireHardware: requireHardware, profiles: [], frames: 0, framesDecoded: 0, missedDeadlines: 0, errors: [error])
    }
}

public enum EncodeBenchmark {
    /// Most frames inside the encoder before the next one waits (the real app would drop instead).
    public static let maxInFlight = 6

    /// Encodes `frames` frames offered at the frame rate without waiting for each output, the
    /// first `scrollFrames` scrolling. `onFrame` receives each encoded frame in order (to write the files).
    public static func run(
        configuration: EncoderConfiguration,
        tiles: Int,
        frames: Int,
        scrollFrames: Int,
        provider: (Int, TileRect, CVPixelBuffer) -> Void,
        onFrame: (TiledFrame) throws -> Void
    ) async -> EncodeResult {
        var result = EncodeResult(
            label: configuration.label + (tiles > 1 ? " em \(tiles) faixas" : ""),
            configuration: configuration, tiles: tiles, frames: 0, scrollFrames: scrollFrames,
            encoders: [], profiles: [], lateFrames: 0, keyFrames: 0, noReordering: true, files: []
        )
        let encoder: TiledEncoder
        do {
            encoder = try TiledEncoder(configuration: configuration, tiles: tiles)
        } catch {
            result.error = String(describing: error)
            return result
        }
        result.encoders = encoder.infos

        let period = 1 / configuration.frameRate
        let start = ContinuousClock.now
        let startTime = MonotonicClock.now()
        let queue = OrderedFrames()
        var encodeTimes: [Double] = []
        var scrollingBytes = 0
        var stillBytes = 0
        var lastDone = startTime

        func handle(_ ready: [Result<TiledFrame, Error>]) throws {
            for outcome in ready {
                let tiled = try outcome.get()
                lastDone = max(lastDone, tiled.doneAt)
                encodeTimes.append(tiled.encodeMilliseconds)
                if tiled.isKeyFrame {
                    result.keyFrames += 1
                    if result.profiles.isEmpty {
                        result.profiles = tiled.frames.compactMap { StreamProfile.read(parameterSets: $0.parameterSets, codec: configuration.codec) }
                    }
                }
                result.noReordering = result.noReordering && tiled.decodeOrderMatchesPresentation
                if tiled.index < scrollFrames { scrollingBytes += tiled.bytes } else { stillBytes += tiled.bytes }
                try onFrame(tiled)
                result.frames += 1
            }
        }

        do {
            for index in 0..<frames {
                let due = start + .seconds(period * Double(index))
                if due > .now { try await Task.sleep(until: due, tolerance: .microseconds(200), clock: .continuous) }
                // Too many frames inside the encoder: it is not keeping up.
                while queue.inFlight >= maxInFlight {
                    try handle(queue.takeReady())
                    try await Task.sleep(for: .milliseconds(1))
                }
                if ContinuousClock.now > due + .seconds(period / 2) { result.lateFrames += 1 }
                queue.markSubmitted()
                encoder.submit(index: index, provider: provider) { queue.deliver(index, $0) }
                result.maxInFlight = max(result.maxInFlight, queue.inFlight)
                try handle(queue.takeReady())
            }
            encoder.finish()
            let deadline = ContinuousClock.now + .seconds(10)
            while queue.taken < frames && ContinuousClock.now < deadline {
                try handle(queue.takeReady())
                try await Task.sleep(for: .milliseconds(1))
            }
            if queue.taken < frames { throw CodecError.noOutput }
        } catch {
            encoder.finish()
            result.error = String(describing: error)
        }

        let elapsed = MonotonicClock.milliseconds(from: startTime, to: lastDone) / 1000
        result.encodeMilliseconds = LatencyStats.summary(encodeTimes)
        result.sustainedFrameRate = elapsed > 0 ? Double(result.frames) / elapsed : nil
        result.megabits = megabits(scrollingBytes + stillBytes, frames: result.frames, rate: configuration.frameRate)
        result.scrollingMegabits = megabits(scrollingBytes, frames: min(result.frames, scrollFrames), rate: configuration.frameRate)
        result.stillMegabits = megabits(stillBytes, frames: max(0, result.frames - scrollFrames), rate: configuration.frameRate)
        return result
    }

    /// Bitrate of `bytes` spread over `frames` frames at `rate`.
    static func megabits(_ bytes: Int, frames: Int, rate: Double) -> Double? {
        guard frames > 0 else { return nil }
        return Double(bytes) * 8 / (Double(frames) / rate) / 1_000_000
    }
}

public enum DecodeBenchmark {
    /// Decodes the tracks (one per tile) in lockstep, one frame per tick at `frameRate`.
    /// `pace: false` decodes as fast as possible (for the tests).
    public static func run(tracks: [[VideoFrame]], files: [String], frameRate: Double = 60, requireHardware: Bool = true, format: DecodedFormat = .nv12, pace: Bool = true) async -> DecodeResult {
        let codec = tracks.first?.first?.codec
        var result = DecodeResult(
            files: files, codec: codec, tiles: tracks.count, format: format, requireHardware: requireHardware,
            profiles: [], frames: tracks.map(\.count).min() ?? 0, framesDecoded: 0, missedDeadlines: 0, errors: []
        )
        var decoders: [VideoDecoder?] = Array(repeating: nil, count: tracks.count)
        var times: [Double] = []
        let period = 1 / frameRate
        let start = ContinuousClock.now

        for index in 0..<result.frames {
            if pace {
                let due = start + .seconds(period * Double(index))
                if due > .now { try? await Task.sleep(until: due, tolerance: .microseconds(200), clock: .continuous) }
            }
            var total = 0.0
            var decodedAll = true
            for (tile, track) in tracks.enumerated() {
                let frame = track[index]
                do {
                    if decoders[tile] == nil {
                        guard frame.isKeyFrame else { throw CodecError.malformedFrame("o stream não começa com um keyframe") }
                        let decoder = try VideoDecoder(codec: frame.codec, parameterSets: frame.parameterSets, requireHardware: requireHardware, format: format)
                        decoders[tile] = decoder
                        if let profile = StreamProfile.read(parameterSets: frame.parameterSets, codec: frame.codec) { result.profiles.append(profile) }
                    }
                    total += try decoders[tile]!.decode(frame).decodeMilliseconds
                } catch {
                    decodedAll = false
                    if result.errors.count < 20 { result.errors.append("quadro \(index), faixa \(tile): \(error)") }
                }
            }
            if decodedAll {
                result.framesDecoded += 1
                times.append(total)
            }
            if pace && ContinuousClock.now > start + .seconds(period * Double(index + 1)) { result.missedDeadlines += 1 }
            // The first frame failed (no hardware decoder, for example): no point in going on.
            if index == 0 && result.framesDecoded == 0 { break }
        }
        result.usingHardware = decoders.compactMap { $0?.usingHardware }.reduce(nil) { ($0 ?? true) && $1 }
        result.decodeMilliseconds = LatencyStats.summary(times)
        return result
    }
}
