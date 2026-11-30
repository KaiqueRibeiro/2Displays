import CoreGraphics
import CoreText
import CoreVideo
import Foundation
import TwoDisplaysKit

/// BGRA frames with fictitious code text, like an editor with syntax highlighting: colored text on
/// a dark background is the hard case for 4:2:0. The frames scroll for `scrollFrames`, then stay
/// still. Never the real screen.
///
/// The text is drawn once into a tall page; each frame copies a window of it, so frames come out
/// at 60 per second even at 4096×2304.
public final class SyntheticFrameSource: @unchecked Sendable {
    public let width: Int
    public let height: Int
    public let scrollFrames: Int
    public let pixelsPerFrame: Int

    private let page: UnsafeMutableRawPointer
    private let pageStride: Int
    private let pageHeight: Int

    public init(width: Int, height: Int, scrollFrames: Int, pixelsPerFrame: Int = 8) {
        precondition(width > 0 && height > 0, "tamanho inválido")
        self.width = width
        self.height = height
        self.scrollFrames = max(0, scrollFrames)
        self.pixelsPerFrame = pixelsPerFrame
        pageHeight = height + self.scrollFrames * pixelsPerFrame
        pageStride = width * 4
        page = UnsafeMutableRawPointer.allocate(byteCount: pageStride * pageHeight, alignment: 64)
        Self.draw(into: page, width: width, height: pageHeight, stride: pageStride)
    }

    deinit {
        page.deallocate()
    }

    /// Rows scrolled at frame `index`.
    public func offset(for index: Int) -> Int {
        min(max(index, 0), scrollFrames) * pixelsPerFrame
    }

    /// Writes frame `index` (or one region of it) into a buffer of the region's size: BGRA as it is,
    /// any other format (420v) drawn in BGRA and converted with the BT.709 matrix.
    public func write(frame index: Int, region: TileRect? = nil, into buffer: CVPixelBuffer) {
        if CVPixelBufferGetPixelFormatType(buffer) != kCVPixelFormatType_32BGRA {
            convertLock.withLock {
                let size = PixelSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
                if scratch?.size != size {
                    scratch = PixelBuffers.makeBuffer(width: size.width, height: size.height).map { (size, $0) }
                }
                if converter == nil { converter = try? PixelConverter() }
                guard let scratch, let converter else { return }
                writeBGRA(frame: index, region: region, into: scratch.buffer)
                try? converter.convert(scratch.buffer, into: buffer)
            }
            return
        }
        writeBGRA(frame: index, region: region, into: buffer)
    }

    private let convertLock = NSLock()
    private var scratch: (size: PixelSize, buffer: CVPixelBuffer)?
    private var converter: PixelConverter?

    private func writeBGRA(frame index: Int, region: TileRect?, into buffer: CVPixelBuffer) {
        let rect = region ?? TileRect(x: 0, y: 0, width: width, height: height)
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let rows = min(rect.height, CVPixelBufferGetHeight(buffer))
        let rowBytes = min(rect.width * 4, stride)
        let top = offset(for: index) + rect.y
        for row in 0..<rows {
            memcpy(base + row * stride, page + (top + row) * pageStride + rect.x * 4, rowBytes)
        }
    }

    /// A new buffer from `pool` with frame `index`.
    public func frame(_ index: Int, region: TileRect? = nil, pool: CVPixelBufferPool) -> CVPixelBuffer? {
        guard let buffer = PixelBuffers.makeBuffer(from: pool) else { return nil }
        write(frame: index, region: region, into: buffer)
        return buffer
    }

    // MARK: - Drawing

    /// Colors of a dark editor theme.
    enum Palette {
        static let background = CGColor(srgbRed: 0.118, green: 0.118, blue: 0.118, alpha: 1)
        static let plain = CGColor(srgbRed: 0.831, green: 0.831, blue: 0.831, alpha: 1)
        static let keyword = CGColor(srgbRed: 0.337, green: 0.612, blue: 0.839, alpha: 1)
        static let string = CGColor(srgbRed: 0.808, green: 0.569, blue: 0.471, alpha: 1)
        static let number = CGColor(srgbRed: 0.710, green: 0.808, blue: 0.659, alpha: 1)
        static let comment = CGColor(srgbRed: 0.416, green: 0.600, blue: 0.333, alpha: 1)
        static let type = CGColor(srgbRed: 0.306, green: 0.788, blue: 0.690, alpha: 1)
    }

    static let lineHeight = 40

    /// The fictitious code of line `index`, as colored pieces.
    static func line(_ index: Int) -> [(String, CGColor)] {
        let indent = String(repeating: " ", count: (index % 4) * 4)
        if index % 7 == 0 {
            return [(indent + "// Comentário fictício \(index): soma os valores da tabela de exemplo e devolve o total.", Palette.comment)]
        }
        let keywords = ["let", "var", "guard let", "return", "if let", "for"]
        var pieces: [(String, CGColor)] = [(indent, Palette.plain)]
        // Repeats the statement so the line crosses the whole width.
        for repeat_ in 0..<3 {
            let n = index * 3 + repeat_
            pieces += [
                (keywords[n % keywords.count] + " ", Palette.keyword),
                ("valor\(n): ", Palette.plain),
                ("Tabela\(n % 9)", Palette.type),
                (" = ", Palette.plain),
                ("\"texto de exemplo \(n)\"", Palette.string),
                (" + ", Palette.plain),
                ("\(n * 37 % 1000)", Palette.number),
                (";  ", Palette.plain),
            ]
        }
        return pieces
    }

    static func draw(into data: UnsafeMutableRawPointer, width: Int, height: Int, stride: Int) {
        let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: data, width: width, height: height, bitsPerComponent: 8, bytesPerRow: stride, space: space, bitmapInfo: bitmapInfo) else {
            memset(data, 0, stride * height)
            return
        }
        context.setFillColor(Palette.background)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setShouldAntialias(true)
        context.setShouldSmoothFonts(false)

        let font = CTFontCreateWithName("Menlo" as CFString, 28, nil)
        let lines = height / lineHeight + 1
        for index in 0..<lines {
            let text = NSMutableAttributedString()
            for (piece, color) in line(index) {
                text.append(NSAttributedString(string: piece, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                ]))
            }
            let ctLine = CTLineCreateWithAttributedString(text)
            // CoreGraphics counts y from the bottom; the first line goes at the top of the page.
            context.textPosition = CGPoint(x: 24, y: CGFloat(height - (index + 1) * lineHeight + 10))
            CTLineDraw(ctLine, context)
        }
        context.flush()
    }
}
