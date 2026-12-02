import CoreMedia
import CoreVideo
import Foundation
import ScreenCaptureKit
import Testing
import TwoDisplaysKit
import TwoDisplaysReceiverCore
@testable import TwoDisplaysSenderCore
import VideoToolbox

@Suite("NV12 to RGB (BT.709, video range)")
struct YCbCrConversionTests {
    let conversion = YCbCrConversion.bt709VideoRange

    /// R′G′B′ (0–255) to 8-bit Y′CbCr, BT.709 video range: the forward conversion.
    func ycbcr(_ r: Double, _ g: Double, _ b: Double) -> (Float, Float, Float) {
        let (kr, kb) = (0.2126, 0.0722)
        let (red, green, blue) = (r / 255, g / 255, b / 255)
        let y = kr * red + (1 - kr - kb) * green + kb * blue
        let cb = (blue - y) / (2 * (1 - kb))
        let cr = (red - y) / (2 * (1 - kr))
        return (Float(16 + 219 * y), Float(128 + 224 * cb), Float(128 + 224 * cr))
    }

    func expectClose(_ rgb: SIMD3<Float>, _ expected: (Double, Double, Double), tolerance: Float = 0.6, _ comment: String) {
        let wanted = SIMD3(Float(expected.0), Float(expected.1), Float(expected.2))
        let difference = abs(rgb * 255 - wanted)
        #expect(difference.max() <= tolerance, "\(comment): \(rgb * 255), esperado \(wanted)")
    }

    @Test("Black, white and gray at the ends of the video range")
    func ends() {
        expectClose(conversion.rgb(y: 16, cb: 128, cr: 128), (0, 0, 0), "preto")
        expectClose(conversion.rgb(y: 235, cb: 128, cr: 128), (255, 255, 255), "branco")
        expectClose(conversion.rgb(y: 125.5, cb: 128, cr: 128), (127.5, 127.5, 127.5), "cinza")
        // Outside the range, clamped like the shader's saturate.
        expectClose(conversion.rgb(y: 0, cb: 128, cr: 128), (0, 0, 0), "abaixo do preto")
        expectClose(conversion.rgb(y: 255, cb: 128, cr: 128), (255, 255, 255), "acima do branco")
    }

    /// Primaries, yellow, and colors of the synthetic editor theme.
    @Test("Reference colors survive the round trip", arguments: [
        [255.0, 0, 0], [0, 255.0, 0], [0, 0, 255.0], [255.0, 255.0, 0],
        [30.0, 30.0, 30.0], [86.0, 156.0, 214.0], [206.0, 145.0, 120.0], [78.0, 201.0, 176.0],
    ])
    func referenceColors(_ color: [Double]) {
        let (y, cb, cr) = ycbcr(color[0], color[1], color[2])
        expectClose(conversion.rgb(y: y, cb: cb, cr: cr), (color[0], color[1], color[2]), tolerance: 0.01, "cor \(color)")
    }

    @Test("The matrix has the usual BT.709 coefficients")
    func coefficients() {
        #expect(abs(conversion.red.x - 1.164384) < 0.0001)
        #expect(abs(conversion.red.z - 1.792741) < 0.0001)
        #expect(abs(conversion.green.y + 0.213249) < 0.0001)
        #expect(abs(conversion.green.z + 0.532909) < 0.0001)
        #expect(abs(conversion.blue.y - 2.112402) < 0.0001)
        #expect(conversion.red.y == 0 && conversion.blue.z == 0)
        #expect(abs(conversion.offset.x - 16.0 / 255) < 0.00001 && abs(conversion.offset.y - 128.0 / 255) < 0.00001)
    }

    @Test("The shader gets the three rows and the offset, as four float4")
    func uniforms() {
        let uniforms = conversion.shaderUniforms
        #expect(uniforms.count == 4)
        #expect(uniforms[0] == SIMD4(conversion.red, 0))
        #expect(uniforms[3] == SIMD4(conversion.offset, 0))
        #expect(MemoryLayout<SIMD4<Float>>.stride * uniforms.count == 64)
        #expect(MetalRenderer.shaderSource.contains("float4 offset"))
    }
}

@Suite("Screen mode of the iMac (1:1)")
struct DisplayModeCheckTests {
    let video = PixelSize.iMacRetina4K

    @Test("“Looks like 2048 × 1152” at 2 pixels per point is pixel for pixel")
    func oneToOne() {
        #expect(DisplayModeCheck.verdict(screenPoints: PixelSize(width: 2048, height: 1152), scale: 2, video: video) == .oneToOne)
        #expect(DisplayModeCheck.warning(.oneToOne, video: video) == nil)
        // The full resolution without HiDPI is 1:1 too.
        #expect(DisplayModeCheck.verdict(screenPoints: video, scale: 1, video: video) == .oneToOne)
    }

    @Test("Any other mode is scaled, and the warning says which mode to pick")
    func scaled() throws {
        let verdict = DisplayModeCheck.verdict(screenPoints: PixelSize(width: 2304, height: 1296), scale: 2, video: video)
        #expect(verdict == .scaled(points: PixelSize(width: 2304, height: 1296), backing: PixelSize(width: 4608, height: 2592)))
        let warning = try #require(DisplayModeCheck.warning(verdict, video: video))
        #expect(warning.contains("parece 2304 × 1296"))
        #expect(warning.contains("parece 2048 × 1152"))
        #expect(warning.contains("Ajustes do Sistema → Monitores"))
        #expect(DisplayModeCheck.verdict(screenPoints: PixelSize(width: 1600, height: 900), scale: 2, video: video) != .oneToOne)
        #expect(DisplayModeCheck.recommendedPoints(for: video) == PixelSize(width: 2048, height: 1152))
    }
}

@Suite("Capture settings (ScreenCaptureKit)")
struct CaptureSettingsTests {
    @Test("The Phase 1 capture: 4096×2304 at 60 fps in 420v, short queue, with the cursor")
    func phase1() {
        let settings = CaptureSettings(for: .phase1)
        #expect(settings.width == 4096 && settings.height == 2304)
        #expect(settings.frameRate == 60)
        #expect(settings.input == .yuv420v)
        #expect(settings.queueDepth == 3)
        #expect(settings.showsCursor)
        #expect(settings.minimumFrameInterval == CMTime(value: 1, timescale: 60))
    }

    @Test("Applied to the stream configuration, without capturing anything")
    func applied() {
        let configuration = SCStreamConfiguration()
        CaptureSettings(for: .phase1).apply(to: configuration)
        #expect(configuration.width == 4096 && configuration.height == 2304)
        #expect(configuration.pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        #expect(configuration.minimumFrameInterval == CMTime(value: 1, timescale: 60))
        #expect(configuration.queueDepth == 3)
        #expect(configuration.showsCursor)
        // The whole display, shrunk to the iMac's size when it has more pixels (#20).
        #expect(configuration.scalesToFit)
        #expect(configuration.preservesAspectRatio)
        #expect(configuration.captureResolution == .best)
        #expect(!configuration.capturesAudio)
        #expect(configuration.colorMatrix == kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        #expect(configuration.colorSpaceName == CGColorSpace.sRGB)

        let bgra = SCStreamConfiguration()
        CaptureSettings(width: 1280, height: 720, input: .bgra).apply(to: bgra)
        #expect(bgra.pixelFormat == kCVPixelFormatType_32BGRA)
    }

    @Test("How much the capture shrinks the display (#20): 0.8 when 5120 pixels become 4096; nothing when they match or are unknown")
    func outputScale() {
        #expect(ScreenCaptureSource.outputScale(captureWidth: 4096, displayPixelWidth: 5120) == 0.8)
        #expect(ScreenCaptureSource.outputScale(captureWidth: 4096, displayPixelWidth: 4096) == nil)
        #expect(ScreenCaptureSource.outputScale(captureWidth: 4096, displayPixelWidth: nil) == nil)
        #expect(ScreenCaptureSource.outputScale(captureWidth: 4096, displayPixelWidth: 0) == nil)
    }

    @Test("The frame's rects and scale, with the shrink, as ScreenCaptureKit hands them (#18, #20)")
    func frameDamage() {
        let info: [SCStreamFrameInfo: Any] = [
            .dirtyRects: [CGRect(x: 1, y: 2, width: 3, height: 4).dictionaryRepresentation],
            .scaleFactor: NSNumber(value: 2.0),
        ]
        #expect(ScreenCaptureSource.damage(info, outputScale: 0.8) == FrameDamage(rects: [CGRect(x: 1, y: 2, width: 3, height: 4)], scaleFactor: 2, outputScale: 0.8))
        #expect(ScreenCaptureSource.damage([.scaleFactor: NSNumber(value: 2.0)]) == nil)
    }

    @Test("The encoder is told the same matrix as the capture and the shader")
    func encoderColor() {
        let properties = EncoderSettings.properties(.phase1)
        #expect(properties[kVTCompressionPropertyKey_YCbCrMatrix as String] == .string(kCVImageBufferYCbCrMatrix_ITU_R_709_2 as String))
        #expect(properties[kVTCompressionPropertyKey_ColorPrimaries as String] == .string(kCVImageBufferColorPrimaries_ITU_R_709_2 as String))
        #expect(PixelInput.yuv420v.pixelFormat == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        #expect(PixelInput.bgra.pixelFormat == kCVPixelFormatType_32BGRA)
    }
}
