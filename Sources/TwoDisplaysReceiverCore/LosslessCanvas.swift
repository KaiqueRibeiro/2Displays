import Foundation
@preconcurrency import Metal
import QuartzCore
import TwoDisplaysKit

/// The receiver's picture in the lossless mode (#19): a texture that keeps the whole screen, on
/// which every piece is copied in the order it came. Showing it may skip states; applying never
/// does, since each piece builds on the ones before.
///
/// Everything goes through the renderer's one command queue, so the GPU applies the pieces, shows
/// the picture and reads it back in the order they were asked for.
public final class LosslessCanvas: @unchecked Sendable {
    public let size: PixelSize
    private let renderer: MetalRenderer
    private let texture: MTLTexture
    private let lock = NSLock()
    /// Applied since the last time the picture was shown.
    private var applied: [UInt32] = []
    /// The last piece applied closed its capture: the picture is whole and can be shown.
    private var whole = false

    public init(renderer: MetalRenderer, size: PixelSize) throws {
        self.renderer = renderer
        self.size = size
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: MetalRenderer.outputFormat, width: size.width, height: size.height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .renderTarget]
        guard let texture = renderer.device.makeTexture(descriptor: descriptor) else { throw MetalRenderer.RendererError.output }
        texture.label = "2Displays sem perdas"
        self.texture = texture
    }

    /// Copies the pieces into the picture. Returns at once; the GPU does it in order.
    public func apply(_ tiles: DecodedTiles) throws {
        guard !tiles.rects.isEmpty else { return }
        let buffer = try tiles.pixels.withUnsafeBytes { pixels -> MTLBuffer in
            guard let base = pixels.baseAddress, let buffer = renderer.device.makeBuffer(bytes: base, length: pixels.count, options: .storageModeShared) else {
                throw MetalRenderer.RendererError.output
            }
            return buffer
        }
        guard let commands = renderer.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else {
            throw MetalRenderer.RendererError.commandBuffer
        }
        for (rect, offset) in zip(tiles.rects, tiles.offsets) {
            blit.copy(
                from: buffer, sourceOffset: offset, sourceBytesPerRow: rect.width * 4, sourceBytesPerImage: rect.width * rect.height * 4,
                sourceSize: MTLSize(width: rect.width, height: rect.height, depth: 1),
                to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: rect.x, y: rect.y, z: 0)
            )
        }
        blit.endEncoding()
        commands.commit()
        lock.withLock {
            applied.append(tiles.sequence)
            whole = tiles.isLast
        }
    }

    /// Whether there is a whole new picture to show.
    public var hasNewPicture: Bool {
        lock.withLock { whole && !applied.isEmpty }
    }

    /// Draws the picture into the layer's next drawable, if a whole new one was applied.
    /// `presented` gets the time it reached the screen (`MonotonicClock`, nil if it never did) and
    /// the pieces it showed.
    /// - Returns: whether it was drawn.
    @discardableResult
    public func present(on layer: CAMetalLayer, presented: @escaping @Sendable (UInt64?, [UInt32]) -> Void) throws -> Bool {
        guard hasNewPicture, let drawable = layer.nextDrawable() else { return false }
        guard let commands = renderer.queue.makeCommandBuffer() else { throw MetalRenderer.RendererError.commandBuffer }
        try encodeCopy(into: drawable.texture, commands)
        let shown = lock.withLock { () -> [UInt32] in
            defer { applied = [] }
            return applied
        }
        drawable.addPresentedHandler { drawable in
            presented(drawable.presentedTime > 0 ? UInt64(drawable.presentedTime * 1_000_000_000) : nil, shown)
        }
        commands.present(drawable)
        commands.commit()
        return true
    }

    /// Checks the picture against the sender's hashes, after every piece applied before. Reading
    /// it back is the GPU's next job; the hashes are computed when it is done, off this thread.
    public func verify(_ request: VerifyRequest, reply: @escaping @Sendable (VerifyResult) -> Void) throws {
        let grid = TileGrid(width: size.width, height: size.height, cell: request.cell)
        try readBack { bytes in
            let mine = bytes.withUnsafeBytes { CellHash.hashes($0.baseAddress!, bytesPerRow: grid.width * 4, grid: grid) }
            reply(VerifyResult.compare(mine, request))
        }
    }

    /// The picture as it is after every piece applied before, read back (for the checks and the tests).
    public func read() throws -> [UInt8] {
        let result = ReadBox()
        let done = DispatchSemaphore(value: 0)
        try readBack { bytes in
            result.bytes = bytes
            done.signal()
        }
        done.wait()
        return result.bytes
    }

    /// The picture drawn through the same copy as the screen, off screen, and read back: the
    /// bytes a drawable would get (for the tests).
    public func readThroughCopy() throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: MetalRenderer.outputFormat, width: size.width, height: size.height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.renderTarget, .shaderRead]
        guard let target = renderer.device.makeTexture(descriptor: descriptor),
              let commands = renderer.queue.makeCommandBuffer()
        else { throw MetalRenderer.RendererError.output }
        try encodeCopy(into: target, commands)
        let buffer = try blitToBuffer(target, commands)
        commands.commit()
        commands.waitUntilCompleted()
        return Array(UnsafeRawBufferPointer(start: buffer.contents(), count: size.width * size.height * 4))
    }

    // MARK: - GPU

    private func encodeCopy(into target: MTLTexture, _ commands: MTLCommandBuffer) throws {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw MetalRenderer.RendererError.commandBuffer }
        encoder.setRenderPipelineState(renderer.copyPipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func blitToBuffer(_ source: MTLTexture, _ commands: MTLCommandBuffer) throws -> MTLBuffer {
        let bytesPerRow = size.width * 4
        guard let buffer = renderer.device.makeBuffer(length: bytesPerRow * size.height, options: .storageModeShared),
              let blit = commands.makeBlitCommandEncoder()
        else { throw MetalRenderer.RendererError.output }
        blit.copy(
            from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
            sourceSize: MTLSize(width: size.width, height: size.height, depth: 1),
            to: buffer, destinationOffset: 0, destinationBytesPerRow: bytesPerRow, destinationBytesPerImage: bytesPerRow * size.height
        )
        blit.endEncoding()
        return buffer
    }

    private func readBack(_ done: @escaping @Sendable ([UInt8]) -> Void) throws {
        guard let commands = renderer.queue.makeCommandBuffer() else { throw MetalRenderer.RendererError.commandBuffer }
        let buffer = try blitToBuffer(texture, commands)
        let count = size.width * size.height * 4
        commands.addCompletedHandler { _ in
            done(Array(UnsafeRawBufferPointer(start: buffer.contents(), count: count)))
        }
        commands.commit()
    }
}

private final class ReadBox: @unchecked Sendable {
    var bytes: [UInt8] = []
}
