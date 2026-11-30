import CGVirtualDisplayPrivate
import CoreGraphics
import Foundation
import TwoDisplaysKit

/// Owns the virtual display. The display exists while `start()` has succeeded and `stop()` has not
/// been called: releasing the private object removes it, and macOS moves its windows back.
@MainActor
public final class VirtualDisplayController {
    public enum ControllerError: Error, Equatable, CustomStringConvertible {
        case alreadyRunning
        case creationFailed
        case settingsRejected

        public var description: String {
            switch self {
            case .alreadyRunning: return "O monitor virtual já está ligado."
            case .creationFailed: return "O macOS recusou criar o monitor virtual (CGVirtualDisplay devolveu nil)."
            case .settingsRejected: return "O macOS recusou os modos do monitor virtual (applySettings devolveu NO)."
            }
        }
    }

    public let configuration: VirtualDisplayConfiguration
    public private(set) var displayID: CGDirectDisplayID?
    /// Called on the main thread if macOS terminates the display on its own.
    public var onTermination: (@MainActor () -> Void)?

    private var display: CGVirtualDisplay?
    private let log = Log.logger("virtual-display")

    public init(configuration: VirtualDisplayConfiguration = .standard()) {
        self.configuration = configuration
    }

    public var isRunning: Bool { display != nil }

    @discardableResult
    public func start() throws -> CGDirectDisplayID {
        try TestEnvironment.refuseInTests("o monitor virtual")
        guard display == nil else { throw ControllerError.alreadyRunning }

        let descriptor = Self.makeDescriptor(configuration)
        descriptor.queue = DispatchQueue.main
        descriptor.terminationHandler = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.handleTermination() }
        }
        guard let display = CGVirtualDisplay(descriptor: descriptor) else {
            throw ControllerError.creationFailed
        }
        guard display.apply(Self.makeSettings(configuration)) else {
            throw ControllerError.settingsRejected
        }

        self.display = display
        self.displayID = display.displayID
        log.notice("Virtual display \(display.displayID, privacy: .public) created, variant \(self.configuration.variant.rawValue, privacy: .public)")
        return display.displayID
    }

    public func stop() {
        guard let display else { return }
        log.notice("Virtual display \(display.displayID, privacy: .public) released")
        self.display = nil
        self.displayID = nil
    }

    private func handleTermination() {
        log.error("macOS terminated the virtual display")
        display = nil
        displayID = nil
        onTermination?()
    }

    static func makeDescriptor(_ configuration: VirtualDisplayConfiguration) -> CGVirtualDisplayDescriptor {
        let descriptor = CGVirtualDisplayDescriptor()
        descriptor.name = configuration.name
        descriptor.maxPixelsWide = configuration.maxPixelsWide
        descriptor.maxPixelsHigh = configuration.maxPixelsHigh
        descriptor.sizeInMillimeters = CGSize(
            width: configuration.sizeInMillimeters.width,
            height: configuration.sizeInMillimeters.height
        )
        descriptor.vendorID = configuration.vendorID
        descriptor.productID = configuration.productID
        descriptor.serialNum = configuration.serialNumber
        descriptor.redPrimary = CGPoint(x: configuration.redPrimary.x, y: configuration.redPrimary.y)
        descriptor.greenPrimary = CGPoint(x: configuration.greenPrimary.x, y: configuration.greenPrimary.y)
        descriptor.bluePrimary = CGPoint(x: configuration.bluePrimary.x, y: configuration.bluePrimary.y)
        descriptor.whitePoint = CGPoint(x: configuration.whitePoint.x, y: configuration.whitePoint.y)
        return descriptor
    }

    static func makeSettings(_ configuration: VirtualDisplayConfiguration) -> CGVirtualDisplaySettings {
        let settings = CGVirtualDisplaySettings()
        settings.hiDPI = configuration.hiDPI ? 1 : 0
        settings.modes = configuration.modes.map {
            CGVirtualDisplayMode(width: $0.width, height: $0.height, refreshRate: $0.refreshRate)
        }
        return settings
    }
}
