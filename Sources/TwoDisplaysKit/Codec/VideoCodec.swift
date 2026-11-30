import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public enum VideoCodec: String, Codable, Sendable, CaseIterable {
    case hevc
    case h264

    public var codecType: CMVideoCodecType {
        switch self {
        case .hevc: kCMVideoCodecType_HEVC
        case .h264: kCMVideoCodecType_H264
        }
    }

    /// Value in the video frame header.
    var wireValue: UInt8 {
        switch self {
        case .hevc: 1
        case .h264: 2
        }
    }

    init?(wireValue: UInt8) {
        switch wireValue {
        case 1: self = .hevc
        case 2: self = .h264
        default: return nil
        }
    }

    public var label: String {
        switch self {
        case .hevc: "HEVC"
        case .h264: "H.264"
        }
    }
}

/// The pixels handed to the encoder.
public enum PixelInput: String, Codable, Sendable, CaseIterable {
    /// BGRA, 8 bits per channel: the encoder converts to 4:2:0 itself.
    case bgra
    /// 4:2:0 biplanar, video range ('420v'): what ScreenCaptureKit can hand over ready, converted
    /// on the GPU, and the encoder's own format.
    case yuv420v

    public var pixelFormat: OSType {
        switch self {
        case .bgra: kCVPixelFormatType_32BGRA
        case .yuv420v: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
    }

    public var label: String {
        switch self {
        case .bgra: "BGRA"
        case .yuv420v: "420v"
        }
    }
}

/// What to encode and how. One encoder session per tile.
public struct EncoderConfiguration: Codable, Equatable, Sendable {
    public var codec: VideoCodec
    public var width: Int
    public var height: Int
    public var megabits: Double
    public var frameRate: Double
    /// Asks for the low-latency rate control (`EnableLowLatencyRateControl`).
    public var lowLatency: Bool
    public var input: PixelInput

    public init(codec: VideoCodec, width: Int, height: Int, megabits: Double, frameRate: Double = 60, lowLatency: Bool, input: PixelInput = .bgra) {
        self.codec = codec
        self.width = width
        self.height = height
        self.megabits = megabits
        self.frameRate = frameRate
        self.lowLatency = lowLatency
        self.input = input
    }

    public var label: String {
        "\(codec.label)\(lowLatency ? " baixa latência" : "") \(width)×\(height) \(EncoderSettings.number(megabits)) Mbps\(input == .bgra ? "" : " (entrada \(input.label))")"
    }

    /// The configuration of Phase 1 (#3): HEVC by the normal hardware encoder, one strip of
    /// 4096×2304, 25 Mbps to start, fed with 420v from the capture (#9).
    public static let phase1 = EncoderConfiguration(codec: .hevc, width: PixelSize.iMacRetina4K.width, height: PixelSize.iMacRetina4K.height, megabits: 25, lowLatency: false, input: .yuv420v)
}

/// The session settings for a configuration, as plain values: built here, applied by `VideoEncoder`.
public enum EncoderSettings {
    /// Key frames only at the start or on request: a practical "no limit".
    public static let maxKeyFrameInterval = 100_000
    public static let maxKeyFrameIntervalSeconds = 3600.0

    public enum Value: Equatable, Sendable {
        case bool(Bool)
        case int(Int)
        case double(Double)
        case string(String)

        var object: CFTypeRef {
            switch self {
            case .bool(let value): value as CFBoolean
            case .int(let value): value as CFNumber
            case .double(let value): value as CFNumber
            case .string(let value): value as CFString
            }
        }
    }

    /// How the encoder is chosen.
    /// - Low latency: `EnableLowLatencyRateControl` (the `rtvc` encoder, which runs on the media engine
    ///   but does not answer `UsingHardwareAcceleratedVideoEncoder`).
    /// - Otherwise: hardware required.
    public static func specification(_ configuration: EncoderConfiguration) -> [String: Value] {
        if configuration.lowLatency {
            return [kVTVideoEncoderSpecification_EnableLowLatencyRateControl as String: .bool(true)]
        }
        return [kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder as String: .bool(true)]
    }

    /// Session properties: real time, no reordering (no B-frames), key frames only at the start
    /// or on request, the bitrate and the profile.
    public static func properties(_ configuration: EncoderConfiguration) -> [String: Value] {
        var properties: [String: Value] = [
            kVTCompressionPropertyKey_RealTime as String: .bool(true),
            kVTCompressionPropertyKey_AllowFrameReordering as String: .bool(false),
            kVTCompressionPropertyKey_AverageBitRate as String: .int(Int(configuration.megabits * 1_000_000)),
            kVTCompressionPropertyKey_ExpectedFrameRate as String: .double(configuration.frameRate),
            kVTCompressionPropertyKey_MaxKeyFrameInterval as String: .int(maxKeyFrameInterval),
            kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration as String: .double(maxKeyFrameIntervalSeconds),
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality as String: .bool(true),
            // BT.709, like the capture (`SCStreamConfiguration.colorMatrix`) and the receiver's shader.
            // With BGRA input, the matrix is also the one the encoder converts with.
            kVTCompressionPropertyKey_YCbCrMatrix as String: .string(kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String),
            kVTCompressionPropertyKey_ColorPrimaries as String: .string(kCVImageBufferColorPrimaries_ITU_R_709_2 as String),
        ]
        switch configuration.codec {
        case .hevc:
            properties[kVTCompressionPropertyKey_ProfileLevel as String] = .string(kVTProfileLevel_HEVC_Main_AutoLevel as String)
        case .h264:
            properties[kVTCompressionPropertyKey_ProfileLevel as String] = .string(kVTProfileLevel_H264_High_AutoLevel as String)
        }
        if !configuration.lowLatency {
            // The low-latency encoder never holds frames; the normal one may unless told not to.
            properties[kVTCompressionPropertyKey_MaxFrameDelayCount as String] = .int(0)
        }
        return properties
    }

    public static func number(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}
