import Foundation
import TwoDisplaysKit

/// Whether the iMac's screen shows the video pixel for pixel.
///
/// The window covers the screen, whose backing store is `points × scale` pixels. Only when that is
/// exactly the video's size ("looks like 2048 × 1152" on the 4K iMac, 2 pixels per point) does
/// each video pixel land on one panel pixel. In any other mode macOS resizes the image.
public enum DisplayModeCheck {
    public enum Verdict: Equatable, Sendable {
        case oneToOne
        /// The screen "looks like" `points`, and its backing store is `backing` pixels.
        case scaled(points: PixelSize, backing: PixelSize)
    }

    public static func verdict(screenPoints: PixelSize, scale: Double, video: PixelSize) -> Verdict {
        let backing = PixelSize(width: Int((Double(screenPoints.width) * scale).rounded()), height: Int((Double(screenPoints.height) * scale).rounded()))
        return backing == video ? .oneToOne : .scaled(points: screenPoints, backing: backing)
    }

    /// The mode to pick in System Settings for 1:1: half the video's size, in points (HiDPI).
    public static func recommendedPoints(for video: PixelSize) -> PixelSize {
        PixelSize(width: video.width / 2, height: video.height / 2)
    }

    /// The warning shown on the iMac, or nil when the image is 1:1.
    public static func warning(_ verdict: Verdict, video: PixelSize) -> String? {
        guard case .scaled(let points, _) = verdict else { return nil }
        let recommended = recommendedPoints(for: video)
        return "O iMac está em “parece \(points.width) × \(points.height)”: a imagem sai redimensionada. "
            + "Para ficar pixel a pixel, escolha “parece \(recommended.width) × \(recommended.height)” em Ajustes do Sistema → Monitores."
    }
}
