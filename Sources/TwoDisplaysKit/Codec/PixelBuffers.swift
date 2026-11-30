import CoreVideo
import Foundation
import VideoToolbox

public enum PixelBuffers {
    /// A pool of IOSurface-backed buffers that Metal can also read and draw into (BGRA by default).
    public static func makePool(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBufferPool? {
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes(width: width, height: height, format: format) as CFDictionary, &pool)
        return pool
    }

    public static func makeBuffer(from pool: CVPixelBufferPool) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    /// One buffer, without a pool.
    public static func makeBuffer(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA) -> CVPixelBuffer? {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, format, attributes(width: width, height: height, format: format) as CFDictionary, &buffer)
        return buffer
    }

    static func attributes(width: Int, height: Int, format: OSType) -> [String: Any] {
        [
            kCVPixelBufferPixelFormatTypeKey as String: format,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any](),
            kCVPixelBufferMetalCompatibilityKey as String: true,
        ]
    }

    /// Copies `rect` of a BGRA buffer into another BGRA buffer of the rectangle's size.
    public static func copy(_ rect: TileRect, from source: CVPixelBuffer, into destination: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(destination, [])
        defer {
            CVPixelBufferUnlockBaseAddress(destination, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let from = CVPixelBufferGetBaseAddress(source), let to = CVPixelBufferGetBaseAddress(destination) else { return }
        let fromStride = CVPixelBufferGetBytesPerRow(source)
        let toStride = CVPixelBufferGetBytesPerRow(destination)
        let rowBytes = min(rect.width * 4, toStride)
        let rows = min(rect.height, CVPixelBufferGetHeight(destination))
        for row in 0..<rows {
            memcpy(to + row * toStride, from + (rect.y + row) * fromStride + rect.x * 4, rowBytes)
        }
    }

    /// PSNR in dB between two BGRA buffers of the same size, over R, G and B.
    /// `step` > 1 samples every n-th pixel on both axes (debug builds are slow on 4K frames).
    public static func psnr(_ a: CVPixelBuffer, _ b: CVPixelBuffer, step: Int = 1) -> Double? {
        let width = CVPixelBufferGetWidth(a)
        let height = CVPixelBufferGetHeight(a)
        guard width == CVPixelBufferGetWidth(b), height == CVPixelBufferGetHeight(b),
              CVPixelBufferGetPixelFormatType(a) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_32BGRA else { return nil }
        CVPixelBufferLockBaseAddress(a, .readOnly)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer {
            CVPixelBufferUnlockBaseAddress(b, .readOnly)
            CVPixelBufferUnlockBaseAddress(a, .readOnly)
        }
        guard let baseA = CVPixelBufferGetBaseAddress(a)?.assumingMemoryBound(to: UInt8.self),
              let baseB = CVPixelBufferGetBaseAddress(b)?.assumingMemoryBound(to: UInt8.self) else { return nil }
        let strideA = CVPixelBufferGetBytesPerRow(a)
        let strideB = CVPixelBufferGetBytesPerRow(b)
        var squared: Double = 0
        var count = 0
        for row in stride(from: 0, to: height, by: step) {
            let rowA = baseA + row * strideA
            let rowB = baseB + row * strideB
            for column in stride(from: 0, to: width, by: step) {
                for channel in 0..<3 {
                    let difference = Double(Int(rowA[column * 4 + channel]) - Int(rowB[column * 4 + channel]))
                    squared += difference * difference
                }
                count += 3
            }
        }
        guard count > 0 else { return nil }
        let mse = squared / Double(count)
        return mse == 0 ? .infinity : 10 * log10(255 * 255 / mse)
    }
}
