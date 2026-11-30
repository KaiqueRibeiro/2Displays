import Foundation
import TwoDisplaysKit

/// One display mode as macOS reports it: the size in points and the backing size in pixels.
public struct DisplayModeInfo: Codable, Equatable, Sendable, CustomStringConvertible {
    public var width: Int
    public var height: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    public var refreshRate: Double
    public var isUsableForDesktopGUI: Bool

    public init(width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, refreshRate: Double, isUsableForDesktopGUI: Bool = true) {
        self.width = width
        self.height = height
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.refreshRate = refreshRate
        self.isUsableForDesktopGUI = isUsableForDesktopGUI
    }

    public var points: PixelSize { PixelSize(width: width, height: height) }
    public var pixels: PixelSize { PixelSize(width: pixelWidth, height: pixelHeight) }

    /// Exactly two pixels per point on both axes.
    public var isHiDPI: Bool { pixelWidth == width * 2 && pixelHeight == height * 2 }

    public var description: String {
        let rate = refreshRate > 0 ? String(format: "%.0f Hz", refreshRate) : "? Hz"
        return "\(points) pt / \(pixels) px @ \(rate)\(isHiDPI ? " HiDPI" : "")"
    }
}

public enum DisplayModeSelection {
    /// The mode with exactly these points and pixels, preferring the refresh rate closest to `refreshRate`.
    /// Virtual displays may report 0 Hz; that counts as a match of last resort.
    public static func bestMode(in modes: [DisplayModeInfo], points: PixelSize, pixels: PixelSize, refreshRate: Double = 60) -> DisplayModeInfo? {
        modes
            .filter { $0.points == points && $0.pixels == pixels && $0.isUsableForDesktopGUI }
            .min { distance($0.refreshRate, refreshRate) < distance($1.refreshRate, refreshRate) }
    }

    private static func distance(_ rate: Double, _ target: Double) -> Double {
        rate <= 0 ? .greatestFiniteMagnitude / 2 : abs(rate - target)
    }
}
