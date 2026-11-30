import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// A `CVPixelBuffer` handed between threads. VideoToolbox and CoreVideo are thread-safe for this use.
public struct PixelBufferBox: @unchecked Sendable {
    public let buffer: CVPixelBuffer
    public init(_ buffer: CVPixelBuffer) { self.buffer = buffer }
}

/// One encoded frame, already in the wire form (length-prefixed NAL units).
public struct EncodedFrame: Sendable {
    public var sequence: UInt32
    public var isKeyFrame: Bool
    /// Presentation and decode times, in frames. nil decode time: the encoder did not set one,
    /// which only happens without reordering.
    public var presentationTime: Int64
    public var decodeTime: Int64?
    public var parameterSets: [Data]
    public var nalUnits: Data
    /// From the submission to the output (ms).
    public var encodeMilliseconds: Double
    public var submittedAt: UInt64
}

/// What the session really is, as VideoToolbox reports it.
public struct EncoderInfo: Codable, Equatable, Sendable {
    public var encoderID: String?
    /// nil when the encoder does not answer (the low-latency `rtvc` does not).
    public var usingHardware: Bool?
    public var requestedProfileLevel: String?
    /// Properties the encoder refused, with the OSStatus.
    public var refusedProperties: [String: Int32]
}

/// A `VTCompressionSession` with the settings of `EncoderSettings`.
public final class VideoEncoder: @unchecked Sendable {
    public let configuration: EncoderConfiguration
    public let info: EncoderInfo
    private let session: VTCompressionSession
    private var frameCount: Int64 = 0

    public init(configuration: EncoderConfiguration) throws {
        self.configuration = configuration
        let specification = EncoderSettings.specification(configuration).mapValues(\.object) as CFDictionary
        let sourceAttributes: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: configuration.input.pixelFormat,
            kCVPixelBufferWidthKey as String: configuration.width,
            kCVPixelBufferHeightKey as String: configuration.height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
        ]
        var created: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: nil,
            width: Int32(configuration.width),
            height: Int32(configuration.height),
            codecType: configuration.codec.codecType,
            encoderSpecification: specification,
            imageBufferAttributes: sourceAttributes as CFDictionary,
            compressedDataAllocator: nil,
            outputCallback: nil,
            refcon: nil,
            compressionSessionOut: &created
        )
        guard status == noErr, let session = created else { throw CodecError.sessionCreationFailed(status) }
        self.session = session

        var refused: [String: Int32] = [:]
        for (key, value) in EncoderSettings.properties(configuration) {
            let result = VTSessionSetProperty(session, key: key as CFString, value: value.object)
            if result != noErr { refused[key] = result }
        }
        VTCompressionSessionPrepareToEncodeFrames(session)

        info = EncoderInfo(
            encoderID: Self.copyProperty(session, kVTCompressionPropertyKey_EncoderID) as? String,
            usingHardware: (Self.copyProperty(session, kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder) as? NSNumber)?.boolValue,
            requestedProfileLevel: Self.copyProperty(session, kVTCompressionPropertyKey_ProfileLevel) as? String,
            refusedProperties: refused
        )
    }

    deinit {
        VTCompressionSessionInvalidate(session)
    }

    /// Hands one frame to the encoder and returns at once; `completion` runs on VideoToolbox's
    /// thread when the frame comes out. Several frames can be in the encoder at the same time,
    /// like in the real app, which captures at 60 Hz without waiting. Call from one thread at a time.
    /// `forceKeyFrame` asks for a key frame now (a receiver's request).
    public func submit(_ pixelBuffer: PixelBufferBox, sequence: UInt32, forceKeyFrame: Bool = false, completion: @escaping @Sendable (Result<EncodedFrame, Error>) -> Void) {
        let presentation = CMTime(value: frameCount, timescale: CMTimeScale(configuration.frameRate.rounded()))
        frameCount += 1
        let duration = CMTime(value: 1, timescale: presentation.timescale)
        let properties: CFDictionary? = forceKeyFrame ? [kVTEncodeFrameOptionKey_ForceKeyFrame as String: true] as CFDictionary : nil
        let codec = configuration.codec
        let submittedAt = MonotonicClock.now()
        let once = ResumeOnce()
        let status = VTCompressionSessionEncodeFrame(
            session,
            imageBuffer: pixelBuffer.buffer,
            presentationTimeStamp: presentation,
            duration: duration,
            frameProperties: properties,
            infoFlagsOut: nil
        ) { status, _, sampleBuffer in
            let doneAt = MonotonicClock.now()
            guard once.claim() else { return }
            guard status == noErr else { return completion(.failure(CodecError.encodeFailed(status))) }
            guard let sampleBuffer else { return completion(.failure(CodecError.noOutput)) }
            do {
                var frame = try Self.package(sampleBuffer, codec: codec, sequence: sequence)
                frame.submittedAt = submittedAt
                frame.encodeMilliseconds = MonotonicClock.milliseconds(from: submittedAt, to: doneAt)
                completion(.success(frame))
            } catch {
                completion(.failure(error))
            }
        }
        if status != noErr, once.claim() {
            completion(.failure(CodecError.encodeFailed(status)))
        }
    }

    /// Encodes one frame and waits for it.
    public func encode(_ pixelBuffer: PixelBufferBox, sequence: UInt32, forceKeyFrame: Bool = false) async throws -> EncodedFrame {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<EncodedFrame, Error>) in
            submit(pixelBuffer, sequence: sequence, forceKeyFrame: forceKeyFrame) { continuation.resume(with: $0) }
        }
    }

    /// Waits for every pending frame.
    public func finish() {
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
    }

    // MARK: - Packaging

    /// The NAL units of a sample buffer and, on key frames, the parameter sets.
    static func package(_ sampleBuffer: CMSampleBuffer, codec: VideoCodec, sequence: UInt32) throws -> EncodedFrame {
        guard let block = CMSampleBufferGetDataBuffer(sampleBuffer) else { throw CodecError.noOutput }
        let length = CMBlockBufferGetDataLength(block)
        var data = Data(count: length)
        let copied = data.withUnsafeMutableBytes { bytes in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: bytes.baseAddress!)
        }
        guard copied == kCMBlockBufferNoErr else { throw CodecError.encodeFailed(copied) }

        var isKeyFrame = true
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
           let first = attachments.first, let notSync = first[kCMSampleAttachmentKey_NotSync] as? Bool {
            isKeyFrame = !notSync
        }

        var parameterSets: [Data] = []
        var headerLength: Int32 = Int32(NALUnits.lengthSize)
        if let format = CMSampleBufferGetFormatDescription(sampleBuffer) {
            (parameterSets, headerLength) = try Self.parameterSets(of: format, codec: codec)
        }
        // The wire form always uses 4-byte lengths.
        if headerLength != Int32(NALUnits.lengthSize) {
            data = NALUnits.join(try Self.split(data, lengthSize: Int(headerLength)))
        }

        let presentation = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let decode = CMSampleBufferGetDecodeTimeStamp(sampleBuffer)
        return EncodedFrame(
            sequence: sequence,
            isKeyFrame: isKeyFrame,
            presentationTime: presentation.value,
            decodeTime: decode.isValid ? decode.value : nil,
            parameterSets: isKeyFrame ? parameterSets : [],
            nalUnits: data,
            encodeMilliseconds: 0,
            submittedAt: 0
        )
    }

    static func parameterSets(of format: CMFormatDescription, codec: VideoCodec) throws -> ([Data], Int32) {
        var count = 0
        var headerLength: Int32 = 0
        let first: OSStatus
        switch codec {
        case .hevc:
            first = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerLength)
        case .h264:
            first = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: 0, parameterSetPointerOut: nil, parameterSetSizeOut: nil, parameterSetCountOut: &count, nalUnitHeaderLengthOut: &headerLength)
        }
        guard first == noErr else { throw CodecError.invalidParameterSets("OSStatus \(first)") }
        var sets: [Data] = []
        for index in 0..<count {
            var pointer: UnsafePointer<UInt8>?
            var size = 0
            let status: OSStatus
            switch codec {
            case .hevc:
                status = CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            case .h264:
                status = CMVideoFormatDescriptionGetH264ParameterSetAtIndex(format, parameterSetIndex: index, parameterSetPointerOut: &pointer, parameterSetSizeOut: &size, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil)
            }
            guard status == noErr, let pointer else { throw CodecError.invalidParameterSets("OSStatus \(status)") }
            sets.append(Data(bytes: pointer, count: size))
        }
        return (sets, headerLength)
    }

    /// Splits NAL units with lengths of any size (1, 2 or 4 bytes).
    static func split(_ data: Data, lengthSize: Int) throws -> [Data] {
        var units: [Data] = []
        var offset = data.startIndex
        while offset < data.endIndex {
            guard data.endIndex - offset >= lengthSize else { throw CodecError.truncatedNAL }
            var length = 0
            for index in offset..<(offset + lengthSize) { length = length << 8 | Int(data[index]) }
            offset += lengthSize
            guard length > 0, data.endIndex - offset >= length else { throw CodecError.truncatedNAL }
            units.append(data.subdata(in: offset..<(offset + length)))
            offset += length
        }
        return units
    }

    private static func copyProperty(_ session: VTCompressionSession, _ key: CFString) -> Any? {
        copySessionProperty(session, key)
    }
}

/// Reads a session property. The value comes retained (+1); the typed pointer releases it when
/// deinitialized, so nothing leaks.
func copySessionProperty(_ session: VTSession, _ key: CFString) -> Any? {
    let pointer = UnsafeMutablePointer<CFTypeRef?>.allocate(capacity: 1)
    pointer.initialize(to: nil)
    defer {
        pointer.deinitialize(count: 1)
        pointer.deallocate()
    }
    let status = VTSessionCopyProperty(session, key: key, allocator: nil, valueOut: UnsafeMutableRawPointer(pointer))
    return status == noErr ? pointer.pointee : nil
}
