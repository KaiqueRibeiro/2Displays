import CoreVideo
import Foundation
import VideoToolbox

/// Converts between pixel formats with VideoToolbox (`VTPixelTransferSession`): BGRA to 420v
/// with the BT.709 matrix, like ScreenCaptureKit does on the GPU for the capture.
///
/// Only the matrix is set: no color matching, so the bytes stay in the same (sRGB) encoding.
public final class PixelConverter: @unchecked Sendable {
    private let session: VTPixelTransferSession
    private let lock = NSLock()

    public init() throws {
        var created: VTPixelTransferSession?
        let status = VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &created)
        guard status == noErr, let created else { throw CodecError.sessionCreationFailed(status) }
        VTSessionSetProperty(created, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix, value: kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        session = created
    }

    deinit {
        VTPixelTransferSessionInvalidate(session)
    }

    /// Writes `source` into `destination`, converting the format. Both must have the same size.
    public func convert(_ source: CVPixelBuffer, into destination: CVPixelBuffer) throws {
        if CVPixelBufferGetPixelFormatType(destination) != kCVPixelFormatType_32BGRA {
            CVBufferSetAttachment(destination, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        }
        let status = lock.withLock { VTPixelTransferSessionTransferImage(session, from: source, to: destination) }
        guard status == noErr else { throw CodecError.conversionFailed(status) }
    }
}
