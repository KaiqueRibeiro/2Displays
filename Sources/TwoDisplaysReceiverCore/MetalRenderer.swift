import CoreVideo
import Foundation
import Metal
import QuartzCore
import TwoDisplaysKit

/// Draws a decoded NV12 frame with Metal, one texture pixel per screen pixel: the luma is read
/// as it is (no filtering), the chroma (half size) interpolated, and BT.709 video range turned
/// into R′G′B′ by the shader with the constants of `YCbCrConversion`.
///
/// The shader is compiled at run time from its source (the Command Line Tools have no Metal
/// compiler). Works on screen (`present`) and off screen (`render`), for the tests and the probe.
public final class MetalRenderer: @unchecked Sendable {
    public enum RendererError: Error, CustomStringConvertible {
        case noDevice
        case shader(String)
        case textureCache(CVReturn)
        case texture(CVReturn)
        case notNV12(OSType)
        case commandBuffer
        case output

        public var description: String {
            switch self {
            case .noDevice: "este Mac não tem um dispositivo Metal"
            case .shader(let detail): "o shader não compilou: \(detail)"
            case .textureCache(let status): "o cache de texturas do Metal falhou (CVReturn \(status))"
            case .texture(let status): "a textura do quadro falhou (CVReturn \(status))"
            case .notNV12(let format): "o quadro não é NV12 (formato \(format))"
            case .commandBuffer: "o Metal não criou o comando"
            case .output: "a imagem de saída não foi criada"
            }
        }
    }

    public static let outputFormat = MTLPixelFormat.bgra8Unorm

    public let device: MTLDevice
    /// One queue for everything: the GPU runs the command buffers in the order they are committed
    /// (the lossless pieces before the picture that shows them, #19).
    let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// The lossless picture to the drawable, pixel for pixel (#19).
    let copyPipeline: MTLRenderPipelineState
    private let cache: CVMetalTextureCache
    private let uniforms: [SIMD4<Float>]
    private let outputLock = NSLock()
    private var outputPool: (size: PixelSize, pool: CVPixelBufferPool)?

    public init(device: MTLDevice? = MTLCreateSystemDefaultDevice(), conversion: YCbCrConversion = .bt709VideoRange) throws {
        guard let device, let queue = device.makeCommandQueue() else { throw RendererError.noDevice }
        self.device = device
        self.queue = queue
        uniforms = conversion.shaderUniforms

        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: Self.shaderSource, options: nil)
        } catch {
            throw RendererError.shader(String(describing: error))
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "2Displays NV12"
        descriptor.vertexFunction = library.makeFunction(name: "twodisplays_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "twodisplays_nv12")
        descriptor.colorAttachments[0].pixelFormat = Self.outputFormat
        let copy = MTLRenderPipelineDescriptor()
        copy.label = "2Displays cópia"
        copy.vertexFunction = library.makeFunction(name: "twodisplays_vertex")
        copy.fragmentFunction = library.makeFunction(name: "twodisplays_copy")
        copy.colorAttachments[0].pixelFormat = Self.outputFormat
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
            copyPipeline = try device.makeRenderPipelineState(descriptor: copy)
        } catch {
            throw RendererError.shader(String(describing: error))
        }

        var created: CVMetalTextureCache?
        let status = CVMetalTextureCacheCreate(nil, nil, device, nil, &created)
        guard status == kCVReturnSuccess, let created else { throw RendererError.textureCache(status) }
        cache = created
    }

    public var deviceName: String { device.name }

    /// Draws `image` into the layer's next drawable and presents it at the next vsync.
    /// `presented` gets the time it reached the screen (`MonotonicClock`), or nil if it never did.
    /// - Returns: false when no drawable was free (the frame is skipped).
    @discardableResult
    public func present(_ image: CVPixelBuffer, on layer: CAMetalLayer, presented: @escaping @Sendable (UInt64?) -> Void) throws -> Bool {
        guard let drawable = layer.nextDrawable() else { return false }
        guard let commands = queue.makeCommandBuffer() else { throw RendererError.commandBuffer }
        let planes = try encode(image, into: drawable.texture, commands)
        drawable.addPresentedHandler { drawable in
            // Host time in seconds, the same clock as `MonotonicClock` (mach absolute time).
            presented(drawable.presentedTime > 0 ? UInt64(drawable.presentedTime * 1_000_000_000) : nil)
        }
        commands.present(drawable)
        commands.addCompletedHandler { _ in planes.release() }
        commands.commit()
        return true
    }

    /// Draws `image` into a BGRA buffer (from a pool kept for the size) and waits for the GPU.
    public func render(_ image: CVPixelBuffer) throws -> CVPixelBuffer {
        let width = CVPixelBufferGetWidth(image)
        let height = CVPixelBufferGetHeight(image)
        let size = PixelSize(width: width, height: height)
        let pool = outputLock.withLock { () -> CVPixelBufferPool? in
            if outputPool?.size != size {
                outputPool = PixelBuffers.makePool(width: width, height: height).map { (size, $0) }
            }
            return outputPool?.pool
        }
        guard let pool, let output = PixelBuffers.makeBuffer(from: pool) else { throw RendererError.output }
        let target = try texture(output, plane: 0, format: Self.outputFormat, width: width, height: height, usage: [.renderTarget, .shaderRead])
        guard let targetTexture = CVMetalTextureGetTexture(target) else { throw RendererError.output }
        guard let commands = queue.makeCommandBuffer() else { throw RendererError.commandBuffer }
        let planes = try encode(image, into: targetTexture, commands)
        commands.commit()
        commands.waitUntilCompleted()
        planes.release()
        withExtendedLifetime(target) {}
        CVMetalTextureCacheFlush(cache, 0)
        return output
    }

    // MARK: - Encoding

    /// Keeps the plane textures alive until the GPU is done with them.
    final class Planes: @unchecked Sendable {
        private var textures: [CVMetalTexture]
        init(_ textures: [CVMetalTexture]) { self.textures = textures }
        func release() { textures.removeAll() }
    }

    private func encode(_ image: CVPixelBuffer, into target: MTLTexture, _ commands: MTLCommandBuffer) throws -> Planes {
        let format = CVPixelBufferGetPixelFormatType(image)
        guard format == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, CVPixelBufferGetPlaneCount(image) == 2 else {
            throw RendererError.notNV12(format)
        }
        let luma = try texture(image, plane: 0, format: .r8Unorm,
                               width: CVPixelBufferGetWidthOfPlane(image, 0), height: CVPixelBufferGetHeightOfPlane(image, 0), usage: [.shaderRead])
        let chroma = try texture(image, plane: 1, format: .rg8Unorm,
                                 width: CVPixelBufferGetWidthOfPlane(image, 1), height: CVPixelBufferGetHeightOfPlane(image, 1), usage: [.shaderRead])

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { throw RendererError.commandBuffer }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(CVMetalTextureGetTexture(luma), index: 0)
        encoder.setFragmentTexture(CVMetalTextureGetTexture(chroma), index: 1)
        var values = uniforms
        encoder.setFragmentBytes(&values, length: MemoryLayout<SIMD4<Float>>.stride * values.count, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return Planes([luma, chroma])
    }

    private func texture(_ buffer: CVPixelBuffer, plane: Int, format: MTLPixelFormat, width: Int, height: Int, usage: MTLTextureUsage) throws -> CVMetalTexture {
        let attributes = [kCVMetalTextureUsage as String: usage.rawValue] as CFDictionary
        var texture: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, attributes, format, width, height, plane, &texture)
        guard status == kCVReturnSuccess, let texture else { throw RendererError.texture(status) }
        return texture
    }

    /// One triangle covers the target; the fragment reads the luma at its own pixel.
    public static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut twodisplays_vertex(uint id [[vertex_id]]) {
        float2 corner = float2(float((id << 1) & 2), float(id & 2));
        VertexOut out;
        out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
        out.uv = corner;
        return out;
    }

    struct Conversion {
        float4 red;
        float4 green;
        float4 blue;
        float4 offset;
    };

    fragment float4 twodisplays_nv12(VertexOut in [[stage_in]],
                                   texture2d<float, access::read> luma [[texture(0)]],
                                   texture2d<float, access::sample> chroma [[texture(1)]],
                                   constant Conversion &conversion [[buffer(0)]]) {
        constexpr sampler bilinear(filter::linear, address::clamp_to_edge, coord::normalized);
        uint2 last = uint2(luma.get_width() - 1, luma.get_height() - 1);
        uint2 pixel = min(uint2(in.position.xy), last);
        float3 ycbcr = float3(luma.read(pixel).r, chroma.sample(bilinear, in.uv).rg) - conversion.offset.xyz;
        float3 rgb = float3(dot(conversion.red.xyz, ycbcr), dot(conversion.green.xyz, ycbcr), dot(conversion.blue.xyz, ycbcr));
        return float4(saturate(rgb), 1.0);
    }

    // The lossless picture (#19): each pixel read where it is, no filter, so the bytes reach the
    // drawable as they came (8 bits in and out of the same format are exact).
    fragment float4 twodisplays_copy(VertexOut in [[stage_in]],
                                     texture2d<float, access::read> picture [[texture(0)]]) {
        uint2 last = uint2(picture.get_width() - 1, picture.get_height() - 1);
        return picture.read(min(uint2(in.position.xy), last));
    }
    """
}
