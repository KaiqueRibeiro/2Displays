import AppKit
import TwoDisplaysKit

/// The overlay (#11): a dark, translucent box in the top-left corner with the lines of
/// `OverlayText`. It is a layer of its own over the video: the video's pixels are never touched,
/// and macOS composes the two on the way out.
public final class StatsOverlayView: NSView {
    public static let inset: CGFloat = 20
    /// The MacBook's menu bar is in the video, at the top of the virtual display: this much of it,
    /// in the virtual display's points, stays clear. 24 points on a screen without a notch, 37 on
    /// the notched ones; 40 covers both.
    public static let menuBarAllowance: CGFloat = 40
    /// Points of the virtual display per pixel of its video (it is HiDPI: 2048 × 1152 points).
    public static let videoPixelsPerPoint: CGFloat = 2
    /// Dark enough that colored code under it does not cross the numbers (0.62 let it through).
    static let background = NSColor(white: 0, alpha: 0.85)
    static let cornerRadius: CGFloat = 10

    private let label = NSTextField(labelWithString: "")

    public init() {
        super.init(frame: .zero)
        wantsLayer = true
        label.font = .monospacedSystemFont(ofSize: 13, weight: .medium)
        label.textColor = .white
        label.maximumNumberOfLines = 0
        label.isSelectable = false
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    public override var isOpaque: Bool { false }

    /// The box is drawn here, not as layer properties, so the off-screen image matches the screen.
    public override func draw(_ dirtyRect: NSRect) {
        Self.background.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
    }

    public func show(_ stats: OverlayStats) {
        show(lines: OverlayText.lines(stats))
    }

    public func show(lines: [String]) {
        label.stringValue = lines.joined(separator: "\n")
    }

    /// The text on screen now (for the tests).
    public var text: String {
        label.stringValue
    }

    private var topConstraint: NSLayoutConstraint?

    /// Pins the overlay to the top-left corner of `container`, inside it.
    public func pin(to container: NSView) {
        translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(self)
        let top = topAnchor.constraint(equalTo: container.topAnchor, constant: Self.inset)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: Self.inset),
            top,
            widthAnchor.constraint(lessThanOrEqualTo: container.widthAnchor, constant: -2 * Self.inset),
        ])
        topConstraint = top
    }

    /// Below the MacBook's menu bar: the video of `videoHeight` pixels fills `containerHeight` points.
    public func moveBelowMenuBar(videoHeight: Int, containerHeight: CGFloat) {
        let top = Self.topInset(videoHeight: videoHeight, containerHeight: containerHeight)
        if topConstraint?.constant != top { topConstraint?.constant = top }
    }

    /// The menu bar's allowance at the scale the video is shown, and the usual margin under it.
    /// The iMac in "looks like 2560 × 1440" shows the 1152 points of the virtual display in 1440,
    /// so the menu bar comes out 25% taller.
    public static func topInset(videoHeight: Int, containerHeight: CGFloat) -> CGFloat {
        let videoPoints = CGFloat(videoHeight) / videoPixelsPerPoint
        guard videoPoints > 0, containerHeight > 0 else { return inset + menuBarAllowance }
        return (menuBarAllowance * containerHeight / videoPoints).rounded(.up) + inset
    }

    /// The overlay with `stats`, drawn off screen at `scale` pixels per point (2 on the iMac in
    /// "looks like 2048 × 1152"). For the tests and the probe's preview: nothing appears anywhere.
    public static func image(_ stats: OverlayStats, scale: CGFloat = 2) -> CGImage? {
        let view = StatsOverlayView()
        view.show(stats)
        let size = view.fittingSize
        guard size.width > 0, size.height > 0 else { return nil }
        view.frame = NSRect(origin: .zero, size: size)
        view.layoutSubtreeIfNeeded()
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int((size.width * scale).rounded(.up)), pixelsHigh: Int((size.height * scale).rounded(.up)),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        view.cacheDisplay(in: view.bounds, to: rep)
        return rep.cgImage
    }
}
