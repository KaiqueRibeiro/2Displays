import CoreVideo
import Foundation
import SyntheticFrames
import TwoDisplaysKit
import TwoDisplaysReceiverCore

/// `render`: the receiver's Metal path off screen (#9). Synthetic frames converted to NV12 (or the
/// frames of a stream, decoded by hardware) go through the receiver's shader into a BGRA texture,
/// which is read back. With synthetic frames it is compared with the source (PSNR).
///
/// Run on the iMac before the owner tests: it checks the shader and the textures on its GPU.
@MainActor
enum RenderCommand {
    struct Result: Codable {
        var device: String
        var source: String
        var width: Int
        var height: Int
        var frames: Int
        var rendered: Int
        /// The GPU work of one frame, from command to readback (ms).
        var renderMilliseconds: LatencySummary?
        /// Against the BGRA source, synthetic frames only (dB).
        var psnr: LatencySummary?
        var errors: [String]
    }

    static let flags: Set<String> = ["--json"]
    static let values: Set<String> = ["--size", "--frames", "--file"]
    /// Below this, the shader's colors or positions are wrong (4:2:0 alone stays well above).
    static let minimumPSNR = 30.0

    static func run(_ options: Options) -> Int32 {
        guard let parsed = CodecCommands.parseCommon(options, flags: flags, values: values) else { return ExitCode.usage }
        let sizeText = options.value("--size") ?? "4096x2304"
        let parts = sizeText.lowercased().split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, (16...8192).contains(parts[0]), (16...8192).contains(parts[1]), parts[0] % 2 == 0, parts[1] % 2 == 0 else {
            Output.usageError("--size precisa ser LARGURAxALTURA com números pares de 16 a 8192 (ex.: 4096x2304)")
            return ExitCode.usage
        }
        guard let frames = Int(options.value("--frames") ?? "120"), (1...3600).contains(frames) else {
            Output.usageError("--frames precisa ser de 1 a 3600")
            return ExitCode.usage
        }

        let renderer: MetalRenderer
        do {
            renderer = try MetalRenderer()
        } catch {
            Output.error("FALHOU: \(error)")
            return ExitCode.checkFailed
        }
        let result: Result
        if let file = options.value("--file") {
            result = renderStream(URL(fileURLWithPath: (file as NSString).expandingTildeInPath), renderer: renderer)
        } else {
            result = renderSynthetic(width: parts[0], height: parts[1], frames: frames, renderer: renderer)
        }

        if parsed.json {
            Output.json(result)
        } else {
            Output.line("Metal: \(result.device)")
            Output.line("\(result.source), \(result.width)×\(result.height): \(result.rendered) de \(result.frames) quadros desenhados")
            if let time = result.renderMilliseconds {
                Output.line(String(format: "Desenho (ms): p50 %.2f · p95 %.2f · máx %.2f", time.p50, time.p95, time.max))
            }
            if let psnr = result.psnr {
                Output.line(String(format: "PSNR contra a origem (dB): mín %.1f · média %.1f", psnr.min, psnr.mean))
            }
            for error in result.errors { Output.error(error) }
        }
        let passed = result.errors.isEmpty && result.rendered == result.frames && (result.psnr.map { $0.min > minimumPSNR } ?? true)
        return passed ? ExitCode.ok : ExitCode.checkFailed
    }

    static func renderSynthetic(width: Int, height: Int, frames: Int, renderer: MetalRenderer) -> Result {
        var result = Result(device: renderer.deviceName, source: "quadros sintéticos em NV12", width: width, height: height, frames: frames, rendered: 0, errors: [])
        let source = SyntheticFrameSource(width: width, height: height, scrollFrames: frames / 2)
        guard let nv12 = PixelBuffers.makePool(width: width, height: height, format: PixelInput.yuv420v.pixelFormat),
              let bgra = PixelBuffers.makePool(width: width, height: height) else {
            result.errors.append("os buffers não foram criados")
            return result
        }
        var times: [Double] = []
        var psnr: [Double] = []
        for index in 0..<frames {
            guard let input = PixelBuffers.makeBuffer(from: nv12), let reference = source.frame(index, pool: bgra) else {
                result.errors.append("quadro \(index): sem buffer")
                break
            }
            source.write(frame: index, into: input)
            do {
                let start = MonotonicClock.now()
                let output = try renderer.render(input)
                times.append(MonotonicClock.milliseconds(from: start, to: MonotonicClock.now()))
                result.rendered += 1
                if let value = PixelBuffers.psnr(reference, output, step: 4) { psnr.append(value) }
            } catch {
                result.errors.append("quadro \(index): \(error)")
                break
            }
        }
        result.renderMilliseconds = LatencyStats.summary(times)
        result.psnr = LatencyStats.summary(psnr)
        return result
    }

    static func renderStream(_ url: URL, renderer: MetalRenderer) -> Result {
        var result = Result(device: renderer.deviceName, source: url.lastPathComponent, width: 0, height: 0, frames: 0, rendered: 0, errors: [])
        let frames: [VideoFrame]
        do {
            frames = try StreamFile.read(url)
        } catch {
            result.errors.append("\(url.lastPathComponent): \(error)")
            return result
        }
        result.frames = frames.count
        result.width = frames.first?.rect.width ?? 0
        result.height = frames.first?.rect.height ?? 0
        var decoder: VideoDecoder?
        var times: [Double] = []
        for frame in frames {
            do {
                if decoder == nil {
                    decoder = try VideoDecoder(codec: frame.codec, parameterSets: frame.parameterSets, format: .nv12)
                }
                let decoded = try decoder!.decode(frame)
                let start = MonotonicClock.now()
                _ = try renderer.render(decoded.image.buffer)
                times.append(MonotonicClock.milliseconds(from: start, to: MonotonicClock.now()))
                result.rendered += 1
            } catch {
                if result.errors.count < 10 { result.errors.append("quadro \(frame.sequence): \(error)") }
                if decoder == nil { break }
            }
        }
        result.renderMilliseconds = LatencyStats.summary(times)
        return result
    }
}
