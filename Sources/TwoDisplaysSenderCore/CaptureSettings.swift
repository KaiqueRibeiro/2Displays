import CoreGraphics
import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import TwoDisplaysKit

/// How the virtual display is captured, as plain values (testable without capturing anything).
public struct CaptureSettings: Codable, Equatable, Sendable {
    public var width: Int
    public var height: Int
    public var frameRate: Double
    /// The format of the captured buffers, handed to the encoder as they are.
    public var input: PixelInput
    /// Frames ScreenCaptureKit may hold: short, so a slow consumer gets recent frames, not old ones.
    /// 3 is the smallest it accepts.
    public var queueDepth: Int
    public var showsCursor: Bool

    public init(width: Int, height: Int, frameRate: Double = 60, input: PixelInput, queueDepth: Int = 3, showsCursor: Bool = true) {
        self.width = width
        self.height = height
        self.frameRate = frameRate
        self.input = input
        self.queueDepth = queueDepth
        self.showsCursor = showsCursor
    }

    /// The capture for an encoder configuration: the same size, rate and pixel format. The lossless
    /// mode (#19) captures BGRA: its pieces are the captured bytes themselves.
    public init(for encoder: EncoderConfiguration, mode: SessionMode = .video) {
        self.init(width: encoder.width, height: encoder.height, frameRate: encoder.frameRate, input: mode == .lossless ? .bgra : encoder.input)
    }

    /// The color space of the captured pixels: the one the virtual display reports (#1).
    public static var colorSpace: CFString { CGColorSpace.sRGB }
    /// The matrix of the 420v conversion: the encoder's and the receiver's (BT.709). Same string
    /// as `CGDisplayStream.yCbCrMatrix_ITU_R_709_2`, which is deprecated.
    public static var colorMatrix: CFString { kCVImageBufferYCbCrMatrix_ITU_R_709_2 }

    public var minimumFrameInterval: CMTime {
        CMTime(value: 1, timescale: CMTimeScale(frameRate.rounded()))
    }

    public func apply(to configuration: SCStreamConfiguration) {
        configuration.width = width
        configuration.height = height
        configuration.minimumFrameInterval = minimumFrameInterval
        configuration.pixelFormat = input.pixelFormat
        configuration.queueDepth = queueDepth
        configuration.showsCursor = showsCursor
        // In "looks like 2560 × 1440" the display has 5120 × 2880 pixels: ScreenCaptureKit takes
        // all of them and shrinks the whole display to the iMac's size, once, on the MacBook (#20).
        // In "looks like 2048 × 1152" the sizes match and nothing is scaled.
        configuration.captureResolution = .best
        configuration.scalesToFit = true
        configuration.preservesAspectRatio = true
        configuration.capturesAudio = false
        configuration.colorSpaceName = Self.colorSpace
        if input == .yuv420v {
            configuration.colorMatrix = Self.colorMatrix
        }
    }
}
