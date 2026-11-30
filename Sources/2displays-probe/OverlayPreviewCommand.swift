import AppKit
import CoreVideo
import Foundation
import ImageIO
import SyntheticFrames
import TwoDisplaysKit
import TwoDisplaysReceiverCore
import UniformTypeIdentifiers

/// `overlay-preview`: the iMac's overlay (#11) with fictitious numbers, drawn off screen over a
/// synthetic code frame and saved as PNG, to check how it reads before the owner sees it.
/// Nothing appears on any screen, and the numbers are made up.
@MainActor
enum OverlayPreviewCommand {
    static let flags: Set<String> = ["--empty"]
    static let values: Set<String> = ["--out"]
    /// A corner of the iMac's screen, in pixels (2 per point).
    static let width = 1800
    static let height = 700

    static func run(_ options: Options) -> Int32 {
        let unknown = options.unknown(allowedFlags: flags, allowedValues: values)
        guard unknown.isEmpty else {
            Output.usageError("Opções desconhecidas: \(unknown.joined(separator: " "))")
            return ExitCode.usage
        }
        guard let out = options.value("--out"), out.lowercased().hasSuffix(".png") else {
            Output.usageError("overlay-preview precisa de --out <arquivo.png>")
            return ExitCode.usage
        }
        let stats = options.flag("--empty") ? OverlayStats() : sample
        guard let overlay = StatsOverlayView.image(stats, scale: 2),
              let image = compose(overlay)
        else {
            Output.error("FALHOU: o overlay não foi desenhado")
            return ExitCode.checkFailed
        }
        let url = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            Output.error("FALHOU: não foi possível criar \(url.path)")
            return ExitCode.checkFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else {
            Output.error("FALHOU: não foi possível gravar \(url.path)")
            return ExitCode.checkFailed
        }
        Output.line("Overlay \(overlay.width)×\(overlay.height) px sobre um quadro sintético \(width)×\(height): \(url.path)")
        return ExitCode.ok
    }

    /// Fictitious numbers: a Wi-Fi second with a spike a few seconds back.
    static var sample: OverlayStats {
        func second(_ index: Double, dropped: Int = 0, megabits: Double, arrival: Double, p50: Double, p95: Double, keyFrames: Int = 0) -> SenderStats {
            SenderStats(snapshot: SessionSnapshot(
                seconds: index, framesCaptured: 60, framesSent: 60 - dropped, framesDropped: dropped, megabits: megabits,
                captureToEncodedP50: 14, captureToArrivalP95: arrival, captureToDisplayedP50: p50, captureToDisplayedP95: p95,
                framesReported: 60 - dropped, framesDisplayed: 58, queuedBytes: 0, clockUncertainty: 1, keyFrames: keyFrames
            ), interface: "Wi-Fi (en0)")
        }
        return OverlayStats(
            sender: [
                second(1, megabits: 12.1, arrival: 30, p50: 62, p95: 69),
                second(2, dropped: 4, megabits: 18.2, arrival: 210, p50: 90, p95: 240, keyFrames: 1),
                second(3, megabits: 11.6, arrival: 33, p50: 63, p95: 71),
                second(4, megabits: 12.4, arrival: 29, p50: 61, p95: 68),
                second(5, megabits: 11.8, arrival: 31, p50: 62, p95: 70),
            ],
            receivedFPS: 60, decodedFPS: 60, displayedFPS: 58, decodeMilliseconds: 4.2, decodeMaxMilliseconds: 9.6
        )
    }

    /// A menu bar of a screen without a notch, in points.
    static let menuBarPoints = 24

    /// The synthetic frame, a band where the MacBook's menu bar would be, and the overlay at its
    /// place below it, as on the iMac in "looks like 2048 × 1152" (one view point per video point).
    static func compose(_ overlay: CGImage) -> CGImage? {
        let source = SyntheticFrameSource(width: width, height: height, scrollFrames: 0)
        guard let buffer = PixelBuffers.makeBuffer(width: width, height: height) else { return nil }
        source.write(frame: 0, into: buffer)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space, bitmapInfo: bitmapInfo
              )
        else { return nil }
        // CoreGraphics counts y from the bottom.
        let menuBar = menuBarPoints * 2
        context.setFillColor(CGColor(gray: 0.32, alpha: 1))
        context.fill(CGRect(x: 0, y: height - menuBar, width: width, height: menuBar))
        let pointsHigh = CGFloat(height) / StatsOverlayView.videoPixelsPerPoint
        let top = Int(StatsOverlayView.topInset(videoHeight: height, containerHeight: pointsHigh) * 2)
        let left = Int(StatsOverlayView.inset * 2)
        context.draw(overlay, in: CGRect(x: left, y: height - top - overlay.height, width: overlay.width, height: overlay.height))
        return context.makeImage()
    }
}
