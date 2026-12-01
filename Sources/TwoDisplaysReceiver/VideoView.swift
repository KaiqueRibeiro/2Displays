import AppKit
import QuartzCore
import TwoDisplaysKit
import TwoDisplaysReceiverCore

/// The video, on a `CAMetalLayer` whose drawable has the video's size in pixels: with the screen
/// in "looks like 2048 × 1152" (2 pixels per point), each video pixel is one panel pixel.
///
/// The layer is marked sRGB, the color space of the virtual display (#1): macOS converts to the
/// iMac's P3 panel on the way out; the bytes of the drawable stay the decoded ones.
///
/// At each vsync it draws the newest decoded frame, if a new one came, and reports when it reached
/// the screen.
final class VideoView: NSView {
    private let metalLayer = CAMetalLayer()
    private let renderer: MetalRenderer
    private var link: CADisplayLink?
    private var frames: LatestFrame<DecodedVideo>?
    /// Lossless sessions (#19): the picture kept on the GPU, and its pieces in order.
    private var canvas: LosslessCanvas?
    private var inbox: LosslessInbox?
    private weak var receiver: VideoSessionReceiver?
    private var failures = 0
    private let log = Log.logger("video")

    init(frame: NSRect, renderer: MetalRenderer) {
        self.renderer = renderer
        super.init(frame: frame)
        metalLayer.device = renderer.device
        metalLayer.pixelFormat = MetalRenderer.outputFormat
        metalLayer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.backgroundColor = NSColor.black.cgColor
        metalLayer.contentsGravity = .resize
        metalLayer.magnificationFilter = .linear
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        nil
    }

    override func makeBackingLayer() -> CALayer {
        metalLayer
    }

    override var isOpaque: Bool { true }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
    }

    /// Starts drawing the frames of a session of `size` pixels.
    func start(size: PixelSize, frames: LatestFrame<DecodedVideo>, receiver: VideoSessionReceiver) {
        stop()
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
        metalLayer.drawableSize = CGSize(width: size.width, height: size.height)
        self.frames = frames
        self.receiver = receiver
        failures = 0
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    /// Starts showing a lossless session of `size` pixels (#19): its pieces come in order through `inbox`.
    func startLossless(size: PixelSize, inbox: LosslessInbox, receiver: VideoSessionReceiver) {
        stop()
        do {
            canvas = try LosslessCanvas(renderer: renderer, size: size)
        } catch {
            log.error("Lossless picture not created: \(String(describing: error), privacy: .public)")
            return
        }
        metalLayer.contentsScale = window?.backingScaleFactor ?? 2
        metalLayer.drawableSize = CGSize(width: size.width, height: size.height)
        self.inbox = inbox
        self.receiver = receiver
        failures = 0
        let link = displayLink(target: self, selector: #selector(step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        frames = nil
        canvas = nil
        inbox = nil
        receiver = nil
    }

    @objc private func step(_ link: CADisplayLink) {
        if let canvas, let inbox { return stepLossless(canvas, inbox) }
        guard let video = frames?.take() else { return }
        let receiver = self.receiver
        let sequence = video.sequence
        do {
            try renderer.present(video.image.buffer, on: metalLayer) { time in
                if let time { receiver?.markDisplayed(sequence: sequence, at: time) }
            }
        } catch {
            failures += 1
            if failures <= 3 { log.error("Frame not drawn: \(String(describing: error), privacy: .public)") }
        }
    }

    /// Every piece that came since the last vsync goes into the picture, in order; checks are
    /// answered after the pieces before them; then the picture is shown if a whole new one is in.
    private func stepLossless(_ canvas: LosslessCanvas, _ inbox: LosslessInbox) {
        let receiver = self.receiver
        do {
            for item in inbox.takeAll() {
                switch item {
                case .tiles(let tiles): try canvas.apply(tiles)
                case .verify(let request, let reply): try canvas.verify(request, reply: reply)
                }
            }
            try canvas.present(on: metalLayer) { time, sequences in
                guard let time else { return }
                for sequence in sequences { receiver?.markDisplayed(sequence: sequence, at: time) }
            }
        } catch {
            failures += 1
            if failures <= 3 { log.error("Lossless picture not drawn: \(String(describing: error), privacy: .public)") }
            // The picture may have missed a piece: ask for all of it again.
            receiver?.requestRefresh()
        }
    }
}
