import CoreGraphics
import CoreMedia
import Foundation
import ScreenCaptureKit
import TwoDisplaysKit

/// Captures one display (the virtual one) with ScreenCaptureKit and hands each new complete frame
/// to the session, with the time it reached that display.
///
/// Needs the Screen Recording permission. Inside the tests it refuses to start.
public final class ScreenCaptureSource: NSObject, VideoFrameSource, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    public enum CaptureError: Error, CustomStringConvertible {
        case permissionDenied
        case displayNotFound(CGDirectDisplayID)
        case failed(String)

        public var description: String {
            switch self {
            case .permissionDenied:
                "o macOS não deu a permissão de Gravação de Tela ao 2Displays"
            case .displayNotFound(let id):
                "o ScreenCaptureKit não encontrou o monitor virtual (\(id))"
            case .failed(let detail):
                "a captura falhou: \(detail)"
            }
        }
    }

    public let displayID: CGDirectDisplayID
    public let settings: CaptureSettings
    /// Called if the capture stops on its own (the display went away, the permission was removed).
    public var onStop: (@Sendable (String) -> Void)?

    private let queue = DispatchQueue(label: "local.2displays.capture", qos: .userInteractive)
    private let lock = NSLock()
    private var stream: SCStream?
    private var handler: (@Sendable (CapturedFrame) -> Void)?
    private let log = Log.logger("capture")
    /// The display's width in pixels, read again every half second (the owner may switch between
    /// "looks like 2560 × 1440" and 2048 × 1152 during a session, #20). Only on `queue`.
    private var displayPixelWidth: Int?
    private var displayPixelWidthReadAt: UInt64?
    private static let displayModeRefresh: UInt64 = 500_000_000

    public init(displayID: CGDirectDisplayID, settings: CaptureSettings) {
        self.displayID = displayID
        self.settings = settings
    }

    /// Whether the app already has the Screen Recording permission (no prompt).
    public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    /// Shows the macOS prompt (only once per app; later it only answers). Returns whether it is granted.
    @discardableResult
    public static func requestPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    public func start(_ handler: @escaping @Sendable (CapturedFrame) -> Void) async throws {
        try TestEnvironment.refuseInTests("a captura de tela")
        guard Self.hasPermission else { throw CaptureError.permissionDenied }
        let display = try await findDisplay(timeout: 3)
        let configuration = SCStreamConfiguration()
        settings.apply(to: configuration)
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            lock.withLock {
                self.handler = handler
                self.stream = stream
            }
            try await stream.startCapture()
        } catch {
            lock.withLock {
                self.handler = nil
                self.stream = nil
            }
            throw CaptureError.failed(String(describing: error))
        }
        log.notice("Capture started on display \(self.displayID, privacy: .public), \(self.settings.input.label, privacy: .public)")
    }

    public func stop() async {
        let stream = lock.withLock { () -> SCStream? in
            defer {
                self.stream = nil
                handler = nil
            }
            return self.stream
        }
        guard let stream else { return }
        try? await stream.stopCapture()
        log.notice("Capture stopped")
    }

    /// A new virtual display takes a moment to show up in ScreenCaptureKit.
    private func findDisplay(timeout: Double) async throws -> SCDisplay {
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                if let display = content.displays.first(where: { $0.displayID == displayID }) { return display }
            } catch {
                let code = (error as NSError).code
                // SCStreamError.userDeclined
                if code == -3801 { throw CaptureError.permissionDenied }
                if Date() > deadline { throw CaptureError.failed(String(describing: error)) }
            }
            if Date() > deadline { throw CaptureError.displayNotFound(displayID) }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    // MARK: - SCStreamOutput, SCStreamDelegate

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = attachments.first,
              let rawStatus = info[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,
              let buffer = sampleBuffer.imageBuffer,
              let handler = lock.withLock({ self.handler })
        else { return }
        // The time the frame reached the display, not the time it was handed over.
        let captureTime = (info[.displayTime] as? UInt64).map(MonotonicClock.nanoseconds(fromMachTime:)) ?? MonotonicClock.now()
        let outputScale = Self.outputScale(captureWidth: CVPixelBufferGetWidth(buffer), displayPixelWidth: currentDisplayPixelWidth())
        handler(CapturedFrame(buffer: buffer, captureTime: captureTime, damage: Self.damage(info, outputScale: outputScale)))
    }

    /// The display's width in pixels (5120 in "looks like 2560 × 1440"), at most half a second old.
    private func currentDisplayPixelWidth() -> Int? {
        let now = MonotonicClock.now()
        if let readAt = displayPixelWidthReadAt, now &- readAt < Self.displayModeRefresh { return displayPixelWidth }
        displayPixelWidth = CGDisplayCopyDisplayMode(displayID)?.pixelWidth
        displayPixelWidthReadAt = now
        return displayPixelWidth
    }

    /// Pixels of the capture per pixel of the display (#20): 0.8 when 5120 become 4096; nil when
    /// they match or the display's size is unknown.
    static func outputScale(captureWidth: Int, displayPixelWidth: Int?) -> Double? {
        guard let displayPixelWidth, displayPixelWidth > 0, captureWidth > 0 else { return nil }
        let scale = Double(captureWidth) / Double(displayPixelWidth)
        return abs(scale - 1) < 0.001 ? nil : scale
    }

    /// What changed since the frame before (#18): the rects as ScreenCaptureKit gives them, its
    /// scale and how much the capture shrinks the display (#20). nil when the frame came without
    /// the rects.
    static func damage(_ info: [SCStreamFrameInfo: Any], outputScale: Double? = nil) -> FrameDamage? {
        guard let list = info[.dirtyRects] as? [Any] else { return nil }
        let rects = list.compactMap { item -> CGRect? in
            guard let dictionary = item as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: dictionary as CFDictionary)
        }
        let scale = (info[.scaleFactor] as? NSNumber)?.doubleValue
        return FrameDamage(rects: rects, scaleFactor: scale, outputScale: outputScale)
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        log.error("Capture stopped by macOS: \(String(describing: error), privacy: .public)")
        lock.withLock {
            self.stream = nil
            handler = nil
        }
        onStop?(String(describing: error))
    }
}
