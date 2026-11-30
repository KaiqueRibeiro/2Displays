import CoreVideo
import Foundation
import SyntheticFrames
import TwoDisplaysKit

/// Small real streams for the tests: synthetic frames through the real VideoToolbox encoder.
public enum CodecSamples {
    /// The configuration of the test streams: small, so debug builds stay fast.
    public static func configuration(_ codec: VideoCodec = .hevc, width: Int = 640, height: Int = 360, megabits: Double = 4) -> EncoderConfiguration {
        EncoderConfiguration(codec: codec, width: width, height: height, megabits: megabits, lowLatency: false)
    }

    /// `count` frames of one tile, the first a key frame.
    public static func frames(count: Int, configuration: EncoderConfiguration = configuration()) async throws -> [VideoFrame] {
        let source = SyntheticFrameSource(width: configuration.width, height: configuration.height, scrollFrames: count)
        let encoder = try TiledEncoder(configuration: configuration, tiles: 1)
        var frames: [VideoFrame] = []
        for index in 0..<count {
            let tiled = try await encoder.encode(index: index) { index, rect, buffer in
                source.write(frame: index, region: rect, into: buffer)
            }
            frames.append(contentsOf: tiled.frames)
        }
        encoder.finish()
        return frames
    }
}
