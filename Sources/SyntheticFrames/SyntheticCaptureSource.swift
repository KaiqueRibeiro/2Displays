import CoreVideo
import Foundation
import TwoDisplaysKit

/// Stands in for ScreenCaptureKit in the tests and in `session-send`: fictitious code text
/// (`SyntheticFrameSource`) delivered at the frame rate, in BGRA or 420v. Never the real screen.
///
/// Remembers which frame each capture time was, so the tests can compare what reached the
/// receiver with its source.
public final class SyntheticCaptureSource: VideoFrameSource, @unchecked Sendable {
    public let source: SyntheticFrameSource
    public let input: PixelInput
    public let frames: Int
    public let frameRate: Double
    /// Frames delivered back to back at each tick (2: a burst that a busy encoder must drop).
    public let burst: Int
    /// Whether each frame says what changed, like ScreenCaptureKit does (#18): the whole frame
    /// while it scrolls (and for the first frame), nothing once it is still. The truth is known
    /// here, so the tests can check the audit against it.
    public let reportsDamage: Bool
    /// With `reportsDamage`: every frame says nothing changed, even while it scrolls (a capture
    /// that misses every change, for the tests of the sweep, #19).
    public let silentDamage: Bool
    /// With `reportsDamage`: the frames are a display shrunk by this much (#20, 0.8 for "looks
    /// like 2560 × 1440"), and the rects come in that display's pixels.
    public let shrunkBy: Double?

    private let pool: CVPixelBufferPool
    private let referencePool: CVPixelBufferPool
    private let queue = DispatchQueue(label: "local.2displays.tests.capture", qos: .userInteractive)
    private let lock = NSLock()
    private var timer: DispatchSourceTimer?
    private var next = 0
    private var indexByTime: [UInt64: Int] = [:]

    public init(
        width: Int, height: Int, input: PixelInput, frames: Int, frameRate: Double = 60, burst: Int = 1,
        reportsDamage: Bool = false, silentDamage: Bool = false, shrunkBy: Double? = nil
    ) {
        source = SyntheticFrameSource(width: width, height: height, scrollFrames: frames / 2)
        self.input = input
        self.frames = frames
        self.frameRate = frameRate
        self.burst = max(1, burst)
        self.reportsDamage = reportsDamage || silentDamage || shrunkBy != nil
        self.silentDamage = silentDamage
        self.shrunkBy = shrunkBy
        pool = PixelBuffers.makePool(width: width, height: height, format: input.pixelFormat)!
        referencePool = PixelBuffers.makePool(width: width, height: height)!
    }

    public func start(_ handler: @escaping @Sendable (CapturedFrame) -> Void) async throws {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: 1 / frameRate, leeway: .microseconds(500))
        timer.setEventHandler { [weak self] in self?.tick(handler) }
        lock.withLock { self.timer = timer }
        timer.resume()
    }

    public func stop() async {
        lock.withLock {
            timer?.cancel()
            timer = nil
        }
    }

    /// Frames delivered so far.
    public var delivered: Int { lock.withLock { next } }

    /// Which frame was captured at `captureTime`.
    public func frameIndex(captureTime: UInt64) -> Int? {
        lock.withLock { indexByTime[captureTime] }
    }

    /// Frame `index` in BGRA, to compare with what the receiver drew.
    public func reference(_ index: Int) -> CVPixelBuffer? {
        source.frame(index, pool: referencePool)
    }

    private func tick(_ handler: @Sendable (CapturedFrame) -> Void) {
        for _ in 0..<burst {
            let index = lock.withLock { () -> Int? in
                guard next < frames else {
                    timer?.cancel()
                    return nil
                }
                defer { next += 1 }
                return next
            }
            guard let index, let buffer = PixelBuffers.makeBuffer(from: pool) else { return }
            source.write(frame: index, into: buffer)
            var time = MonotonicClock.now()
            lock.withLock {
                // Two frames of a burst may read the same nanosecond.
                while indexByTime[time] != nil { time += 1 }
                indexByTime[time] = index
            }
            handler(CapturedFrame(buffer: buffer, captureTime: time, damage: reportsDamage ? damage(index) : nil))
        }
    }

    /// The whole frame when it differs from the one before (the first frame, and while scrolling),
    /// in the display's pixels when it is shrunk.
    func damage(_ index: Int) -> FrameDamage {
        let moved = !silentDamage && (index == 0 || source.offset(for: index) != source.offset(for: index - 1))
        let toDisplay = 1 / (shrunkBy ?? 1)
        let whole = CGRect(x: 0, y: 0, width: Double(source.width) * toDisplay, height: Double(source.height) * toDisplay)
        return FrameDamage(rects: moved ? [whole] : [], scaleFactor: 2, outputScale: shrunkBy)
    }
}
