import Foundation
import TwoDisplaysKit

/// Everything needed to create the virtual display, as plain values (testable without creating one).
public struct VirtualDisplayConfiguration: Codable, Equatable, Sendable {
    /// A: one HiDPI mode given in points (DeskPad style).
    /// B: the same plus a 1:1 mode at full pixel size, in case A does not produce the HiDPI mode.
    /// C: "looks like 2560 × 1440", 5120 × 2880 pixels, plus the 2048 × 1152 mode (#18). The
    /// capture shrinks it to the iMac's 4096 × 2304 once, on the MacBook: the app's display (#20).
    public enum Variant: String, Codable, Sendable, CaseIterable {
        case a, b, c
    }

    public struct Mode: Codable, Equatable, Sendable {
        public var width: UInt32
        public var height: UInt32
        public var refreshRate: Double

        public init(width: UInt32, height: UInt32, refreshRate: Double) {
            self.width = width
            self.height = height
            self.refreshRate = refreshRate
        }
    }

    /// CIE 1931 xy chromaticity.
    public struct Chromaticity: Codable, Equatable, Sendable {
        public var x: Double
        public var y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct Millimeters: Codable, Equatable, Sendable {
        public var width: Double
        public var height: Double

        public init(width: Double, height: Double) {
            self.width = width
            self.height = height
        }
    }

    public var variant: Variant
    public var name: String
    public var maxPixelsWide: UInt32
    public var maxPixelsHigh: UInt32
    public var sizeInMillimeters: Millimeters
    /// Stable identifiers: macOS remembers the arrangement per vendor/product/serial.
    public var vendorID: UInt32
    public var productID: UInt32
    public var serialNumber: UInt32
    public var redPrimary: Chromaticity
    public var greenPrimary: Chromaticity
    public var bluePrimary: Chromaticity
    public var whitePoint: Chromaticity
    public var hiDPI: Bool
    /// In points when `hiDPI` is true.
    public var modes: [Mode]

    /// The iMac Retina 4K 21.5" panel: 4096×2304 pixels, "looks like 2048×1152", 60 Hz, Display P3.
    /// Variant C: the same panel in "looks like 2560 × 1440" (5120 × 2880 pixels).
    public static func standard(variant: Variant = .a) -> VirtualDisplayConfiguration {
        let panel = PixelSize(width: 4096, height: 2304)
        let pixels = variant == .c ? PixelSize(width: 5120, height: 2880) : panel
        let points = PixelSize(width: pixels.width / 2, height: pixels.height / 2)
        var modes = [Mode(width: UInt32(points.width), height: UInt32(points.height), refreshRate: 60)]
        switch variant {
        case .a:
            break
        case .b:
            modes.append(Mode(width: UInt32(pixels.width), height: UInt32(pixels.height), refreshRate: 60))
        case .c:
            modes.append(Mode(width: UInt32(panel.width / 2), height: UInt32(panel.height / 2), refreshRate: 60))
        }
        return VirtualDisplayConfiguration(
            variant: variant,
            name: "2Displays",
            maxPixelsWide: UInt32(pixels.width),
            maxPixelsHigh: UInt32(pixels.height),
            sizeInMillimeters: PhysicalSize.millimeters(diagonalInches: 21.5, aspectWidth: 16, aspectHeight: 9),
            vendorID: 0x5445,  // "TE"
            productID: 0x0001,
            serialNumber: 0x0001,
            redPrimary: DisplayP3.red,
            greenPrimary: DisplayP3.green,
            bluePrimary: DisplayP3.blue,
            whitePoint: DisplayP3.whiteD65,
            hiDPI: true,
            modes: modes
        )
    }

    /// The app's display (#20): "looks like 2560 × 1440" first, the default (the owner wants the
    /// most space), and "looks like 2048 × 1152", chosen in System Settings → Displays. Either way
    /// the capture is the iMac's 4096 × 2304, shrunk once on the MacBook when the mode is 2560.
    public static var app: VirtualDisplayConfiguration { standard(variant: .c) }

    /// The mode the receiver needs for 1:1: half the pixels in points when HiDPI.
    public var targetPoints: PixelSize {
        hiDPI
            ? PixelSize(width: Int(maxPixelsWide) / 2, height: Int(maxPixelsHigh) / 2)
            : PixelSize(width: Int(maxPixelsWide), height: Int(maxPixelsHigh))
    }

    public var targetPixels: PixelSize {
        PixelSize(width: Int(maxPixelsWide), height: Int(maxPixelsHigh))
    }
}

/// Display P3 primaries with the D65 white point, the gamut of the iMac Retina 4K panel.
public enum DisplayP3 {
    public static let red = VirtualDisplayConfiguration.Chromaticity(x: 0.680, y: 0.320)
    public static let green = VirtualDisplayConfiguration.Chromaticity(x: 0.265, y: 0.690)
    public static let blue = VirtualDisplayConfiguration.Chromaticity(x: 0.150, y: 0.060)
    public static let whiteD65 = VirtualDisplayConfiguration.Chromaticity(x: 0.3127, y: 0.3290)
}

public enum PhysicalSize {
    /// Width and height of a panel from its diagonal and aspect ratio, rounded to whole millimeters.
    public static func millimeters(diagonalInches: Double, aspectWidth: Double, aspectHeight: Double) -> VirtualDisplayConfiguration.Millimeters {
        let diagonal = diagonalInches * 25.4
        let hypotenuse = (aspectWidth * aspectWidth + aspectHeight * aspectHeight).squareRoot()
        return .init(
            width: (diagonal * aspectWidth / hypotenuse).rounded(),
            height: (diagonal * aspectHeight / hypotenuse).rounded()
        )
    }
}
