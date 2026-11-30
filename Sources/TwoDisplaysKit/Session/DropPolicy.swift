import Foundation

/// When the sender drops a captured frame instead of encoding it.
///
/// Dropping happens before the encoder, never after: an encoded P-frame depends on the previous
/// one, so a frame that left the encoder must reach the receiver. A frame that never entered the
/// encoder leaves no hole in the chain.
public struct DropPolicy: Codable, Equatable, Sendable {
    public enum Reason: String, Codable, Sendable {
        /// Too many frames inside the encoder: it is not keeping up.
        case encoderBusy
        /// Too many bytes sent and not confirmed by the receiver yet (`FrameAck`): the network is
        /// not keeping up (a Wi-Fi spike). Sending more would only queue older images.
        case networkBacklog
    }

    public enum Decision: Equatable, Sendable {
        case encode
        case drop(Reason)
    }

    /// Frames inside the encoder at the same time. At 17 ms per 4K frame (#3), 3 frames is
    /// already two frame periods behind.
    public var maxFramesInEncoder: Int
    /// The unconfirmed bytes, in time at the session's bitrate (ms).
    public var maxQueueMilliseconds: Double
    /// The unconfirmed bytes never limited below this: a key frame is many times the average frame.
    public var minQueueBytes: Int

    public init(maxFramesInEncoder: Int = 3, maxQueueMilliseconds: Double = 100, minQueueBytes: Int = 256 * 1024) {
        self.maxFramesInEncoder = maxFramesInEncoder
        self.maxQueueMilliseconds = maxQueueMilliseconds
        self.minQueueBytes = minQueueBytes
    }

    /// The most bytes that may be on their way, unconfirmed, at `megabits` per second.
    public func maxQueuedBytes(megabits: Double) -> Int {
        max(minQueueBytes, Int(megabits * 1_000_000 / 8 * maxQueueMilliseconds / 1000))
    }

    public func decide(framesInEncoder: Int, queuedBytes: Int, megabits: Double) -> Decision {
        if framesInEncoder >= maxFramesInEncoder { return .drop(.encoderBusy) }
        if queuedBytes > maxQueuedBytes(megabits: megabits) { return .drop(.networkBacklog) }
        return .encode
    }
}
