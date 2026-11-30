import AppKit
import CoreGraphics
import Foundation
import TwoDisplaysKit

/// Reads (and, for our own virtual display, changes) what macOS reports about a display.
@MainActor
public enum DisplayInspector {
    public enum InspectorError: Error, CustomStringConvertible {
        case modeNotFound(PixelSize, PixelSize)
        case configurationFailed(CGError)

        public var description: String {
            switch self {
            case .modeNotFound(let points, let pixels):
                return "O monitor não oferece o modo \(points) pt / \(pixels) px."
            case .configurationFailed(let error):
                return "O macOS recusou trocar o modo (CGError \(error.rawValue))."
            }
        }
    }

    public static func onlineDisplays() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &ids, &count) == .success else { return [] }
        return Array(ids.prefix(Int(count)))
    }

    public static func isOnline(_ id: CGDirectDisplayID) -> Bool {
        onlineDisplays().contains(id)
    }

    /// Every mode, including the "duplicate low resolution" ones where the HiDPI variants live.
    public static func modes(of id: CGDirectDisplayID) -> [DisplayModeInfo] {
        cgModes(of: id).map(info)
    }

    public static func currentMode(of id: CGDirectDisplayID) -> DisplayModeInfo? {
        CGDisplayCopyDisplayMode(id).map(info)
    }

    /// Switches the display to the given mode until this process exits (`.forAppOnly`).
    public static func setMode(points: PixelSize, pixels: PixelSize, refreshRate: Double = 60, on id: CGDirectDisplayID) throws {
        try TestEnvironment.refuseInTests("a configuração de monitores")
        let candidates = cgModes(of: id)
        guard let wanted = DisplayModeSelection.bestMode(in: candidates.map(info), points: points, pixels: pixels, refreshRate: refreshRate),
              let mode = candidates.first(where: { info($0) == wanted })
        else { throw InspectorError.modeNotFound(points, pixels) }

        var config: CGDisplayConfigRef?
        var status = CGBeginDisplayConfiguration(&config)
        guard status == .success else { throw InspectorError.configurationFailed(status) }
        status = CGConfigureDisplayWithDisplayMode(config, id, mode, nil)
        guard status == .success else {
            CGCancelDisplayConfiguration(config)
            throw InspectorError.configurationFailed(status)
        }
        status = CGCompleteDisplayConfiguration(config, .forAppOnly)
        guard status == .success else { throw InspectorError.configurationFailed(status) }
    }

    /// Bounds in the global coordinate space, in points.
    public static func bounds(of id: CGDirectDisplayID) -> CGRect {
        CGDisplayBounds(id)
    }

    public static func colorSpaceName(of id: CGDirectDisplayID) -> String? {
        CGDisplayCopyColorSpace(id).name as String?
    }

    /// The NSScreen for this display, if AppKit already knows it.
    public static func screen(for id: CGDirectDisplayID) -> NSScreen? {
        NSScreen.screens.first { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == id
        }
    }

    private static func cgModes(of id: CGDirectDisplayID) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(id, options) as? [CGDisplayMode]) ?? []
    }

    private static func info(_ mode: CGDisplayMode) -> DisplayModeInfo {
        DisplayModeInfo(
            width: mode.width,
            height: mode.height,
            pixelWidth: mode.pixelWidth,
            pixelHeight: mode.pixelHeight,
            refreshRate: mode.refreshRate,
            isUsableForDesktopGUI: mode.isUsableForDesktopGUI()
        )
    }
}
