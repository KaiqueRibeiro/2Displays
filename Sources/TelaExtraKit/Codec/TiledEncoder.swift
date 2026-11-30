import CoreVideo
import Foundation

/// One encoder per tile, fed from the same full frame. With one tile it is a plain encoder.
public final class TiledEncoder: @unchecked Sendable {
    /// The full frame and the total bitrate; each tile gets its share.
    public let configuration: EncoderConfiguration
    public let rects: [TileRect]
    public let encoders: [VideoEncoder]
    private let pools: [CVPixelBufferPool]

    public init(configuration: EncoderConfiguration, tiles: Int) throws {
        self.configuration = configuration
        rects = TileLayout.strips(width: configuration.width, height: configuration.height, count: tiles)
        var encoders: [VideoEncoder] = []
        var pools: [CVPixelBufferPool] = []
        for rect in rects {
            var tile = configuration
            tile.width = rect.width
            tile.height = rect.height
            tile.megabits = configuration.megabits * Double(rect.width) / Double(configuration.width)
            encoders.append(try VideoEncoder(configuration: tile))
            guard let pool = PixelBuffers.makePool(width: rect.width, height: rect.height, format: configuration.input.pixelFormat) else {
                throw CodecError.sessionCreationFailed(-1)
            }
            pools.append(pool)
        }
        self.encoders = encoders
        self.pools = pools
    }

    public var infos: [EncoderInfo] { encoders.map(\.info) }

    /// Hands the tiles of frame `index` to the encoders and returns at once. `provider` writes each
    /// tile's pixels; `captureTime` is taken after that, before encoding. `completion` runs when
    /// every tile came out. Call from one thread at a time.
    public func submit(index: Int, forceKeyFrame: Bool = false, provider: (Int, TileRect, CVPixelBuffer) -> Void, completion: @escaping @Sendable (Result<TiledFrame, Error>) -> Void) {
        var buffers: [PixelBufferBox] = []
        for (rect, pool) in zip(rects, pools) {
            guard let buffer = PixelBuffers.makeBuffer(from: pool) else { return completion(.failure(CodecError.noOutput)) }
            provider(index, rect, buffer)
            buffers.append(PixelBufferBox(buffer))
        }
        let captureTime = MonotonicClock.now()
        let rects = self.rects
        let codec = configuration.codec
        let collector = TileCollector(count: rects.count) { results in
            completion(Result {
                let encoded = try results.map { try $0.get() }
                let frames = zip(rects, encoded).enumerated().map { tile, pair in
                    VideoFrame(
                        tile: UInt8(tile), tileCount: UInt8(rects.count), codec: codec,
                        flags: pair.1.isKeyFrame ? .keyFrame : [], sequence: UInt32(index), captureTime: captureTime,
                        rect: pair.0, parameterSets: pair.1.parameterSets, nalUnits: pair.1.nalUnits
                    )
                }
                return TiledFrame(index: index, captureTime: captureTime, frames: frames, encoded: encoded)
            })
        }
        for (tile, buffer) in buffers.enumerated() {
            encoders[tile].submit(buffer, sequence: UInt32(index), forceKeyFrame: forceKeyFrame) { collector.set(tile, $0) }
        }
    }

    /// Encodes one frame and waits for every tile.
    public func encode(index: Int, forceKeyFrame: Bool = false, provider: (Int, TileRect, CVPixelBuffer) -> Void) async throws -> TiledFrame {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<TiledFrame, Error>) in
            submit(index: index, forceKeyFrame: forceKeyFrame, provider: provider) { continuation.resume(with: $0) }
        }
    }

    /// Waits until every frame handed to the encoders came out.
    public func finish() {
        encoders.forEach { $0.finish() }
    }
}

public struct TiledFrame: Sendable {
    public var index: Int
    public var captureTime: UInt64
    /// One per tile, ready for the wire.
    public var frames: [VideoFrame]
    public var encoded: [EncodedFrame]

    public init(index: Int, captureTime: UInt64, frames: [VideoFrame], encoded: [EncodedFrame]) {
        self.index = index
        self.captureTime = captureTime
        self.frames = frames
        self.encoded = encoded
    }

    /// From capture to the last tile out of its encoder (ms).
    public var encodeMilliseconds: Double {
        encoded.map { $0.encodeMilliseconds + MonotonicClock.milliseconds(from: captureTime, to: $0.submittedAt) }.max() ?? 0
    }

    /// When the last tile came out (sender clock).
    public var doneAt: UInt64 {
        captureTime &+ UInt64(max(0, encodeMilliseconds) * 1_000_000)
    }

    public var bytes: Int { frames.reduce(0) { $0 + $1.nalUnits.count + $1.parameterSets.reduce(0) { $0 + $1.count } } }
    public var isKeyFrame: Bool { frames.first?.isKeyFrame ?? false }
    /// No reordering: the decode time is absent or equal to the presentation time.
    public var decodeOrderMatchesPresentation: Bool { encoded.allSatisfy { $0.decodeTime == nil || $0.decodeTime == $0.presentationTime } }
}

/// Waits for every tile of one frame.
final class TileCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var results: [Result<EncodedFrame, Error>?]
    private let done: @Sendable ([Result<EncodedFrame, Error>]) -> Void

    init(count: Int, done: @escaping @Sendable ([Result<EncodedFrame, Error>]) -> Void) {
        results = Array(repeating: nil, count: count)
        self.done = done
    }

    func set(_ tile: Int, _ result: Result<EncodedFrame, Error>) {
        let complete: [Result<EncodedFrame, Error>]? = lock.withLock {
            results[tile] = result
            return results.allSatisfy { $0 != nil } ? results.map { $0! } : nil
        }
        if let complete { done(complete) }
    }
}

/// Frames coming out of the encoders, handed back in order, whatever thread finished first.
public final class OrderedFrames: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [Int: Result<TiledFrame, Error>] = [:]
    private var next = 0
    private var submitted = 0

    public init() {}

    /// Counts a frame handed to the encoders.
    public func markSubmitted() {
        lock.withLock { submitted += 1 }
    }

    public func deliver(_ index: Int, _ result: Result<TiledFrame, Error>) {
        lock.withLock { waiting[index] = result }
    }

    /// The frames ready in order, from the next expected one.
    public func takeReady() -> [Result<TiledFrame, Error>] {
        lock.withLock {
            var ready: [Result<TiledFrame, Error>] = []
            while let result = waiting.removeValue(forKey: next) {
                ready.append(result)
                next += 1
            }
            return ready
        }
    }

    /// Frames handed to the encoders and not out yet.
    public var inFlight: Int {
        lock.withLock { submitted - next - waiting.count }
    }

    /// Frames handed back so far.
    public var taken: Int { lock.withLock { next } }
}
