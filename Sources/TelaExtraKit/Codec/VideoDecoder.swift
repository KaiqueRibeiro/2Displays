import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// The pixel format the decoder writes.
public enum DecodedFormat: String, Codable, Sendable {
    /// 4:2:0 biplanar, the decoder's own format: what the receiver will draw with Metal.
    case nv12
    /// BGRA, converted by VideoToolbox: for comparing with the source in the tests.
    case bgra

    var pixelFormat: OSType {
        switch self {
        case .nv12: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        case .bgra: kCVPixelFormatType_32BGRA
        }
    }
}

public struct DecodedFrame: Sendable {
    public var sequence: UInt32
    public var image: PixelBufferBox
    /// From the submission to the output (ms).
    public var decodeMilliseconds: Double
    public var decodedAt: UInt64
}

/// A `VTDecompressionSession` that requires hardware unless told otherwise.
///
/// A malformed frame or invalid parameter sets throw `CodecError`; they never crash.
public final class VideoDecoder: @unchecked Sendable {
    public let codec: VideoCodec
    public let requireHardware: Bool
    public let format: DecodedFormat
    private var formatDescription: CMVideoFormatDescription
    private var session: VTDecompressionSession
    private var parameterSets: [Data]
    /// VideoToolbox failed on a frame: the session is rebuilt at the next key frame, so bad data
    /// can never leave the decoder stuck.
    private var needsNewSession = false

    /// - Parameter requireHardware: false only for diagnosis (`--allow-sw`).
    public init(codec: VideoCodec, parameterSets: [Data], requireHardware: Bool = true, format: DecodedFormat = .nv12) throws {
        self.codec = codec
        self.requireHardware = requireHardware
        self.format = format
        self.parameterSets = parameterSets
        formatDescription = try Self.makeFormatDescription(codec: codec, parameterSets: parameterSets)
        session = try Self.makeSession(formatDescription, requireHardware: requireHardware, format: format)
    }

    deinit {
        VTDecompressionSessionInvalidate(session)
    }

    /// Whether VideoToolbox reports a hardware decoder for this session.
    public var usingHardware: Bool? {
        (copySessionProperty(session, kVTDecompressionPropertyKey_UsingHardwareAcceleratedVideoDecoder) as? NSNumber)?.boolValue
    }

    /// Decodes one frame. New parameter sets (a key frame after a change) rebuild the session.
    public func decode(_ frame: VideoFrame) throws -> DecodedFrame {
        guard frame.codec == codec else { throw CodecError.malformedFrame("codec \(frame.codec), esperado \(codec)") }
        if frame.isKeyFrame, !frame.parameterSets.isEmpty, frame.parameterSets != parameterSets {
            let newFormat = try Self.makeFormatDescription(codec: codec, parameterSets: frame.parameterSets)
            if !VTDecompressionSessionCanAcceptFormatDescription(session, formatDescription: newFormat) {
                VTDecompressionSessionInvalidate(session)
                session = try Self.makeSession(newFormat, requireHardware: requireHardware, format: format)
            }
            formatDescription = newFormat
            parameterSets = frame.parameterSets
        } else if needsNewSession && frame.isKeyFrame {
            VTDecompressionSessionInvalidate(session)
            session = try Self.makeSession(formatDescription, requireHardware: requireHardware, format: format)
            needsNewSession = false
        }
        // Checks the lengths before VideoToolbox reads them.
        _ = try NALUnits.split(frame.nalUnits)
        let sample = try Self.makeSampleBuffer(frame.nalUnits, format: formatDescription, sequence: frame.sequence)

        let result = DecodeResult()
        let submittedAt = MonotonicClock.now()
        let status = VTDecompressionSessionDecodeFrame(session, sampleBuffer: sample, flags: [], infoFlagsOut: nil) { status, _, image, _, _ in
            result.set(status: status, image: image, at: MonotonicClock.now())
        }
        VTDecompressionSessionWaitForAsynchronousFrames(session)
        guard status == noErr else {
            needsNewSession = true
            throw CodecError.decodeFailed(status)
        }
        let (outputStatus, image, doneAt) = result.get()
        guard outputStatus == noErr else {
            needsNewSession = true
            throw CodecError.decodeFailed(outputStatus)
        }
        guard let image else { throw CodecError.noOutput }
        return DecodedFrame(
            sequence: frame.sequence,
            image: PixelBufferBox(image),
            decodeMilliseconds: MonotonicClock.milliseconds(from: submittedAt, to: doneAt),
            decodedAt: doneAt
        )
    }

    /// The picture size the parameter sets declare (after the conformance window), without creating a session.
    public static func dimensions(codec: VideoCodec, parameterSets: [Data]) throws -> PixelSize {
        let format = try makeFormatDescription(codec: codec, parameterSets: parameterSets)
        let size = CMVideoFormatDescriptionGetPresentationDimensions(format, usePixelAspectRatio: false, useCleanAperture: true)
        return PixelSize(width: Int(size.width.rounded()), height: Int(size.height.rounded()))
    }

    // MARK: - Building

    static func makeFormatDescription(codec: VideoCodec, parameterSets: [Data]) throws -> CMVideoFormatDescription {
        let needed = codec == .hevc ? 3 : 2
        guard parameterSets.count >= needed, parameterSets.allSatisfy({ !$0.isEmpty }) else {
            throw CodecError.invalidParameterSets("\(parameterSets.count) conjuntos, esperado \(needed)")
        }
        // The pointers must stay valid during the call: copy into one buffer.
        let total = parameterSets.reduce(0) { $0 + $1.count }
        let storage = UnsafeMutablePointer<UInt8>.allocate(capacity: total)
        defer { storage.deallocate() }
        var pointers: [UnsafePointer<UInt8>] = []
        var sizes: [Int] = []
        var offset = 0
        for set in parameterSets {
            set.copyBytes(to: storage + offset, count: set.count)
            pointers.append(UnsafePointer(storage + offset))
            sizes.append(set.count)
            offset += set.count
        }
        var description: CMFormatDescription?
        let status: OSStatus
        switch codec {
        case .hevc:
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: Int32(NALUnits.lengthSize), extensions: nil, formatDescriptionOut: &description)
        case .h264:
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(allocator: nil, parameterSetCount: pointers.count, parameterSetPointers: pointers, parameterSetSizes: sizes, nalUnitHeaderLength: Int32(NALUnits.lengthSize), formatDescriptionOut: &description)
        }
        guard status == noErr, let description else { throw CodecError.invalidParameterSets("OSStatus \(status)") }
        return description
    }

    static func makeSession(_ format: CMVideoFormatDescription, requireHardware: Bool, format output: DecodedFormat) throws -> VTDecompressionSession {
        var specification: [String: Any] = [:]
        if requireHardware {
            specification[kVTVideoDecoderSpecification_RequireHardwareAcceleratedVideoDecoder as String] = true
        } else {
            specification[kVTVideoDecoderSpecification_EnableHardwareAcceleratedVideoDecoder as String] = true
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(format)
        let attributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: output.pixelFormat,
            kCVPixelBufferWidthKey as String: Int(dimensions.width),
            kCVPixelBufferHeightKey as String: Int(dimensions.height),
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
        var session: VTDecompressionSession?
        let status = VTDecompressionSessionCreate(allocator: nil, formatDescription: format, decoderSpecification: specification as CFDictionary, imageBufferAttributes: attributes as CFDictionary, outputCallback: nil, decompressionSessionOut: &session)
        guard status == noErr, let session else {
            if requireHardware {
                throw CodecError.hardwareUnavailable("OSStatus \(status) ao criar a sessão")
            }
            throw CodecError.sessionCreationFailed(status)
        }
        return session
    }

    static func makeSampleBuffer(_ nalUnits: Data, format: CMVideoFormatDescription, sequence: UInt32) throws -> CMSampleBuffer {
        guard !nalUnits.isEmpty else { throw CodecError.emptyNAL }
        var block: CMBlockBuffer?
        var status = CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: nalUnits.count, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: nalUnits.count, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        guard status == kCMBlockBufferNoErr, let block else { throw CodecError.decodeFailed(status) }
        status = nalUnits.withUnsafeBytes { bytes in
            CMBlockBufferReplaceDataBytes(with: bytes.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: nalUnits.count)
        }
        guard status == kCMBlockBufferNoErr else { throw CodecError.decodeFailed(status) }

        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 60), presentationTimeStamp: CMTime(value: CMTimeValue(sequence), timescale: 60), decodeTimeStamp: .invalid)
        var size = nalUnits.count
        var sample: CMSampleBuffer?
        status = CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample)
        guard status == noErr, let sample else { throw CodecError.decodeFailed(status) }
        return sample
    }

    /// The output of one decode call, written by VideoToolbox's thread.
    private final class DecodeResult: @unchecked Sendable {
        private let lock = NSLock()
        private var status: OSStatus = CodecError.noOutputStatus
        private var image: CVImageBuffer?
        private var at: UInt64 = 0

        func set(status: OSStatus, image: CVImageBuffer?, at: UInt64) {
            lock.withLock {
                self.status = status
                self.image = image
                self.at = at
            }
        }

        func get() -> (OSStatus, CVImageBuffer?, UInt64) {
            lock.withLock { (status, image, at) }
        }
    }
}

extension CodecError {
    /// Placeholder status while no output arrived.
    static let noOutputStatus: OSStatus = -1
}
