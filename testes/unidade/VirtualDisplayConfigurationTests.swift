import Foundation
import Testing
import TwoDisplaysKit
@testable import TwoDisplaysSenderCore

@Suite("Virtual display configuration")
struct VirtualDisplayConfigurationTests {
    @Test("A 21.5-inch 16:9 panel measures 476 × 268 mm")
    func physicalSize() {
        let size = PhysicalSize.millimeters(diagonalInches: 21.5, aspectWidth: 16, aspectHeight: 9)
        #expect(size == .init(width: 476, height: 268))
    }

    @Test("Standard variant A: 4096×2304 pixels, one 2048×1152 mode in points, HiDPI")
    func variantA() {
        let configuration = VirtualDisplayConfiguration.standard(variant: .a)
        #expect(configuration.maxPixelsWide == 4096)
        #expect(configuration.maxPixelsHigh == 2304)
        #expect(configuration.hiDPI)
        #expect(configuration.modes == [.init(width: 2048, height: 1152, refreshRate: 60)])
        #expect(configuration.sizeInMillimeters == .init(width: 476, height: 268))
        #expect(configuration.name == "2Displays")
    }

    @Test("Variant B adds the full-pixel mode")
    func variantB() {
        let configuration = VirtualDisplayConfiguration.standard(variant: .b)
        #expect(configuration.modes == [
            .init(width: 2048, height: 1152, refreshRate: 60),
            .init(width: 4096, height: 2304, refreshRate: 60),
        ])
    }

    @Test("Variant C: \"looks like 2560 × 1440\" on 5120 × 2880 pixels, and the 2048 × 1152 mode too, same panel size")
    func variantC() {
        let configuration = VirtualDisplayConfiguration.standard(variant: .c)
        #expect(configuration.maxPixelsWide == 5120)
        #expect(configuration.maxPixelsHigh == 2880)
        #expect(configuration.hiDPI)
        #expect(configuration.modes == [
            .init(width: 2560, height: 1440, refreshRate: 60),
            .init(width: 2048, height: 1152, refreshRate: 60),
        ])
        #expect(configuration.targetPoints == PixelSize(width: 2560, height: 1440))
        #expect(configuration.targetPixels == PixelSize(width: 5120, height: 2880))
        #expect(configuration.sizeInMillimeters == .init(width: 476, height: 268))
        #expect(configuration.vendorID == VirtualDisplayConfiguration.standard(variant: .a).vendorID)
    }

    @Test("The app's display (#20): variant C, 2560 first (the default), 2048 offered, the same identity as before")
    func app() {
        let app = VirtualDisplayConfiguration.app
        #expect(app == .standard(variant: .c))
        #expect(app.modes.first == .init(width: 2560, height: 1440, refreshRate: 60))
        #expect(app.modes.contains(.init(width: 2048, height: 1152, refreshRate: 60)))
        #expect(app.hiDPI)
        // The same vendor, product and serial: macOS keeps where the owner put the display.
        let before = VirtualDisplayConfiguration.standard(variant: .a)
        #expect(app.vendorID == before.vendorID && app.productID == before.productID && app.serialNumber == before.serialNumber)
        #expect(app.redPrimary == before.redPrimary && app.whitePoint == before.whitePoint)
    }

    @Test("Display P3 primaries with the D65 white point")
    func primaries() {
        let configuration = VirtualDisplayConfiguration.standard()
        #expect(configuration.redPrimary == .init(x: 0.680, y: 0.320))
        #expect(configuration.greenPrimary == .init(x: 0.265, y: 0.690))
        #expect(configuration.bluePrimary == .init(x: 0.150, y: 0.060))
        #expect(configuration.whitePoint == .init(x: 0.3127, y: 0.3290))
    }

    @Test("The target for 1:1 is 2048×1152 points backed by 4096×2304 pixels")
    func target() {
        let configuration = VirtualDisplayConfiguration.standard()
        #expect(configuration.targetPoints == PixelSize(width: 2048, height: 1152))
        #expect(configuration.targetPixels == PixelSize(width: 4096, height: 2304))

        var flat = configuration
        flat.hiDPI = false
        #expect(flat.targetPoints == PixelSize(width: 4096, height: 2304))
    }

    @Test("The identifiers are stable, so macOS remembers the arrangement")
    func stableIdentifiers() {
        #expect(VirtualDisplayConfiguration.standard(variant: .a).vendorID == VirtualDisplayConfiguration.standard(variant: .b).vendorID)
        #expect(VirtualDisplayConfiguration.standard().serialNumber == VirtualDisplayConfiguration.standard().serialNumber)
    }

    @Test("Round-trips through JSON (the probe prints it)")
    func codable() throws {
        let configuration = VirtualDisplayConfiguration.standard(variant: .b)
        let data = try JSONEncoder().encode(configuration)
        #expect(try JSONDecoder().decode(VirtualDisplayConfiguration.self, from: data) == configuration)
    }

    @Test("The private descriptor and settings receive every value (objects only, no display is created)")
    @MainActor
    func privateObjects() {
        let configuration = VirtualDisplayConfiguration.standard(variant: .b)
        let descriptor = VirtualDisplayController.makeDescriptor(configuration)
        #expect(descriptor.name == "2Displays")
        #expect(descriptor.maxPixelsWide == 4096)
        #expect(descriptor.maxPixelsHigh == 2304)
        #expect(descriptor.sizeInMillimeters == CGSize(width: 476, height: 268))
        #expect(descriptor.vendorID == configuration.vendorID)
        #expect(descriptor.serialNum == configuration.serialNumber)
        #expect(descriptor.redPrimary == CGPoint(x: 0.680, y: 0.320))
        #expect(descriptor.whitePoint == CGPoint(x: 0.3127, y: 0.3290))

        let settings = VirtualDisplayController.makeSettings(configuration)
        #expect(settings.hiDPI == 1)
        #expect(settings.modes.map(\.width) == [2048, 4096])
        #expect(settings.modes.map(\.height) == [1152, 2304])
        #expect(settings.modes.allSatisfy { $0.refreshRate == 60 })
    }
}

@Suite("Display mode selection")
struct DisplayModeSelectionTests {
    let points = PixelSize(width: 2048, height: 1152)
    let pixels = PixelSize(width: 4096, height: 2304)

    /// A fictitious mode list like the one macOS reports for a HiDPI display.
    let modes: [DisplayModeInfo] = [
        .init(width: 4096, height: 2304, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 60),
        .init(width: 2048, height: 1152, pixelWidth: 2048, pixelHeight: 1152, refreshRate: 60),
        .init(width: 2048, height: 1152, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 30),
        .init(width: 2048, height: 1152, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 60),
        .init(width: 1024, height: 576, pixelWidth: 2048, pixelHeight: 1152, refreshRate: 60),
    ]

    @Test("Picks the HiDPI mode at 60 Hz")
    func picksHiDPI() throws {
        let mode = try #require(DisplayModeSelection.bestMode(in: modes, points: points, pixels: pixels))
        #expect(mode.isHiDPI)
        #expect(mode.refreshRate == 60)
        #expect(mode.points == points)
    }

    @Test("Returns nil when the HiDPI mode is not offered")
    func missing() {
        let flatOnly = modes.filter { !$0.isHiDPI }
        #expect(DisplayModeSelection.bestMode(in: flatOnly, points: points, pixels: pixels) == nil)
    }

    @Test("A mode reported at 0 Hz is accepted only when nothing better exists")
    func zeroHertz() throws {
        let zero = DisplayModeInfo(width: 2048, height: 1152, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 0)
        let thirty = DisplayModeInfo(width: 2048, height: 1152, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 30)
        #expect(DisplayModeSelection.bestMode(in: [zero, thirty], points: points, pixels: pixels) == thirty)
        #expect(DisplayModeSelection.bestMode(in: [zero], points: points, pixels: pixels) == zero)
    }

    @Test("Modes not usable for the desktop are ignored")
    func unusable() {
        let unusable = DisplayModeInfo(width: 2048, height: 1152, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 60, isUsableForDesktopGUI: false)
        #expect(DisplayModeSelection.bestMode(in: [unusable], points: points, pixels: pixels) == nil)
    }

    @Test("HiDPI means exactly two pixels per point on both axes")
    func hiDPI() {
        #expect(DisplayModeInfo(width: 2048, height: 1152, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 60).isHiDPI)
        #expect(!DisplayModeInfo(width: 2304, height: 1296, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 60).isHiDPI)
        #expect(!DisplayModeInfo(width: 4096, height: 2304, pixelWidth: 4096, pixelHeight: 2304, refreshRate: 60).isHiDPI)
    }
}
