import CoreVideo
import Foundation
import Metal
import SyntheticFrames
import TwoDisplaysKit

/// `lossless-bench` (#18): what the lossless mode would cost, on this Mac, before it is built.
///
/// - Each cell of a synthetic frame (fictitious code text, and random noise as the worst case)
///   compressed on its own, with every core: the ratio and the time, per codec and cell size.
/// - The way back: decompressing every cell (checked byte for byte) and sending them to a GPU
///   texture, the full screen and a single small cell.
/// - The BGRA → 420v conversion (`VTPixelTransferSession`) and reading a BGRA surface on the CPU.
///
/// Run it on both Macs: compressing matters on the MacBook, decompressing and uploading on the iMac.
@MainActor
enum LosslessBenchCommand {
    struct CaseResult: Codable {
        var content: String
        var codec: TileCodec
        var cell: Int
        var cells: Int
        var solidCells: Int
        var rawCells: Int
        var rawBytes: Int
        var sentBytes: Int
        var ratio: Double
        var compressMilliseconds: LatencySummary?
        var compressMegabytesPerSecond: Double?
        /// Into ordinary memory.
        var decompressMilliseconds: LatencySummary?
        var decompressMegabytesPerSecond: Double?
        /// Straight into the shared buffer the GPU copies from.
        var decompressIntoGPUBufferMilliseconds: LatencySummary?
        /// Per repeat, summed over the threads: filling the solid cells, and decoding the others.
        var solidThreadMilliseconds: Double
        var decodeThreadMilliseconds: Double
        /// One thread's decoding speed, in bytes out.
        var decodeMegabytesPerSecondPerThread: Double?
        var compressedCells: Int
        var uploadMilliseconds: LatencySummary?
        var roundTripExact: Bool
    }

    struct Report: Codable {
        var probeVersion = Probe.version
        var architecture = NetCommands.architecture
        var device: String?
        var threads: Int
        var width: Int
        var height: Int
        var repeats: Int
        var cases: [CaseResult] = []
        /// One small cell sent to the GPU on its own (typing, the cursor).
        var smallCellUploadMilliseconds: LatencySummary?
        var smallCell: Int?
        /// The whole frame, BGRA → 420v with the BT.709 matrix.
        var conversionMilliseconds: LatencySummary?
        /// The whole frame read from a BGRA surface on the CPU (lock + copy).
        var cpuReadMilliseconds: LatencySummary?
        var errors: [String] = []
    }

    static let flags: Set<String> = ["--json"]
    static let values: Set<String> = ["--size", "--cell", "--codec", "--repeat", "--threads"]
    /// Threads compressing and decompressing (`--threads`, every core by default).
    static var workers = ProcessInfo.processInfo.activeProcessorCount

    static func run(_ options: Options) -> Int32 {
        let unknown = options.unknown(allowedFlags: flags, allowedValues: values)
        guard unknown.isEmpty else {
            Output.usageError("Opção desconhecida: \(unknown.joined(separator: " "))")
            return ExitCode.usage
        }
        if let option = options.missingValue(values) {
            Output.usageError("\(option) precisa de um valor")
            return ExitCode.usage
        }
        let sizeText = options.value("--size") ?? "4096x2304"
        let size = sizeText.lowercased().split(separator: "x").compactMap { Int($0) }
        guard size.count == 2, (16...8192).contains(size[0]), (16...8192).contains(size[1]), size[0] % 2 == 0, size[1] % 2 == 0 else {
            Output.usageError("--size precisa ser LARGURAxALTURA com números pares de 16 a 8192 (ex.: 4096x2304)")
            return ExitCode.usage
        }
        let cells = (options.value("--cell") ?? "64,128,256").split(separator: ",").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard !cells.isEmpty, cells.allSatisfy({ ($0 ?? 0) >= 8 && ($0 ?? 0) <= 1024 }) else {
            Output.usageError("--cell precisa de tamanhos de 8 a 1024 separados por vírgula (ex.: 64,128,256)")
            return ExitCode.usage
        }
        let codecs = (options.value("--codec") ?? "lz4,lzfse").split(separator: ",").map { TileCodec(rawValue: String($0).trimmingCharacters(in: .whitespaces)) }
        guard !codecs.isEmpty, codecs.allSatisfy({ $0 != nil }) else {
            Output.usageError("--codec precisa de lz4 e/ou lzfse, separados por vírgula")
            return ExitCode.usage
        }
        guard let repeats = Int(options.value("--repeat") ?? "5"), (1...100).contains(repeats) else {
            Output.usageError("--repeat precisa de 1 a 100")
            return ExitCode.usage
        }
        let cores = ProcessInfo.processInfo.activeProcessorCount
        guard let threads = Int(options.value("--threads") ?? String(cores)), (1...64).contains(threads) else {
            Output.usageError("--threads precisa de 1 a 64")
            return ExitCode.usage
        }
        workers = threads

        let width = size[0], height = size[1]
        var report = Report(threads: threads, width: width, height: height, repeats: repeats)
        let gpu = GPU()
        report.device = gpu?.device.name

        guard let code = codeFrame(width: width, height: height), let noise = noiseFrame(width: width, height: height) else {
            Output.error("FALHOU: não foi possível criar os quadros sintéticos")
            return ExitCode.checkFailed
        }
        for (content, frame) in [("código", code), ("ruído", noise)] {
            for codec in codecs.compactMap({ $0 }) {
                for cell in cells.compactMap({ $0 }) {
                    // The noise is only the worst case: one cell size is enough.
                    if content == "ruído", cell != cells.compactMap({ $0 }).first { continue }
                    report.cases.append(measure(frame, content: content, codec: codec, cell: cell, repeats: repeats, gpu: gpu))
                }
            }
        }

        let small = cells.compactMap { $0 }.min() ?? 64
        report.smallCell = small
        report.smallCellUploadMilliseconds = gpu.flatMap { smallCellUpload($0, width: width, height: height, cell: small) }
        report.conversionMilliseconds = conversion(code, repeats: max(repeats, 10), errors: &report.errors)
        report.cpuReadMilliseconds = cpuRead(code, repeats: max(repeats, 10))
        if gpu == nil { report.errors.append("sem Metal neste Mac: o envio para a GPU não foi medido") }

        let exact = report.cases.allSatisfy(\.roundTripExact)
        if !exact { report.errors.append("a ida e volta não deu os mesmos bytes") }
        if options.flag("--json") {
            Output.json(report)
        } else {
            printTable(report)
        }
        return exact ? ExitCode.ok : ExitCode.checkFailed
    }

    // MARK: - Frames

    /// Fictitious code text (the synthetic frames of every other test).
    static func codeFrame(width: Int, height: Int) -> CVPixelBuffer? {
        guard let buffer = PixelBuffers.makeBuffer(width: width, height: height) else { return nil }
        SyntheticFrameSource(width: width, height: height, scrollFrames: 0).write(frame: 0, into: buffer)
        return buffer
    }

    /// Random pixels from a fixed seed: nothing compresses, every cell goes raw.
    static func noiseFrame(width: Int, height: Int) -> CVPixelBuffer? {
        guard let buffer = PixelBuffers.makeBuffer(width: width, height: height) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        var state: UInt64 = 0x2D15_7A75_0018
        for row in 0..<height {
            let line = (base + row * stride).bindMemory(to: UInt32.self, capacity: width)
            for column in 0..<width {
                // xorshift64*: fast and fixed.
                state ^= state >> 12; state ^= state << 25; state ^= state >> 27
                line[column] = UInt32(truncatingIfNeeded: (state &* 2_685_821_657_736_338_717) >> 32) | 0xFF00_0000
            }
        }
        return buffer
    }

    // MARK: - One case

    static func measure(_ frame: CVPixelBuffer, content: String, codec: TileCodec, cell: Int, repeats: Int, gpu: GPU?) -> CaseResult {
        let width = CVPixelBufferGetWidth(frame), height = CVPixelBufferGetHeight(frame)
        let grid = TileGrid(width: width, height: height, cell: cell)
        let rects = grid.rects
        let cellBytes = cell * cell * 4
        let workers = self.workers

        CVPixelBufferLockBaseAddress(frame, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        let base = UnsafeRawPointer(CVPixelBufferGetBaseAddress(frame)!)
        let stride = CVPixelBufferGetBytesPerRow(frame)

        // Each cell's place in the output, and its compressed bytes.
        let packed = UnsafeMutableRawPointer.allocate(byteCount: rects.count * cellBytes, alignment: 64)
        defer { packed.deallocate() }
        let sizes = UnsafeMutablePointer<Int>.allocate(capacity: rects.count)
        defer { sizes.deallocate() }
        let encodings = UnsafeMutablePointer<TileEncoding>.allocate(capacity: rects.count)
        defer { encodings.deallocate() }

        var compressTimes: [Double] = []
        for _ in 0..<repeats {
            let started = MonotonicClock.now()
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                let compressor = TileCompressor(codec: codec)
                let scratch = UnsafeMutableRawPointer.allocate(byteCount: cellBytes, alignment: 64)
                defer { scratch.deallocate() }
                var index = worker
                while index < rects.count {
                    let rect = rects[index]
                    let rawCount = rect.width * rect.height * 4
                    TileBytes.extract(rect, from: base, bytesPerRow: stride, into: scratch)
                    let source = UnsafeRawBufferPointer(start: scratch, count: rawCount)
                    let output = packed + index * cellBytes
                    if let color = TileBytes.solidColor(source) {
                        output.storeBytes(of: color, as: UInt32.self)
                        sizes[index] = 4
                        encodings[index] = .solid
                    } else {
                        let written = compressor.compress(source, into: UnsafeMutableRawBufferPointer(start: output, count: rawCount))
                        if written > 0 {
                            sizes[index] = written
                            encodings[index] = TileEncoding(codec)
                        } else {
                            memcpy(output, scratch, rawCount)
                            sizes[index] = rawCount
                            encodings[index] = .raw
                        }
                    }
                    index += workers
                }
            }
            compressTimes.append(MonotonicClock.milliseconds(from: started, to: MonotonicClock.now()))
        }

        let rawBytes = width * height * 4
        let sentBytes = (0..<rects.count).reduce(0) { $0 + sizes[$1] }
        let solid = (0..<rects.count).filter { encodings[$0] == .solid }.count
        let raw = (0..<rects.count).filter { encodings[$0] == .raw }.count

        // The way back, checked against the source, twice: into ordinary memory, and straight into
        // the buffer the GPU copies from. Each cell gets a slot with room to spare: the decoder may
        // write the extra byte of the size check, which must never be the first byte of the next
        // cell (another thread's).
        let slot = cellBytes + 64
        let failures = FailureFlag()
        let split = TimeSplit()
        func decompressAll(into unpacked: UnsafeMutableRawPointer) -> [Double] {
            var times: [Double] = []
            for _ in 0..<repeats {
                let started = MonotonicClock.now()
                DispatchQueue.concurrentPerform(iterations: workers) { worker in
                    let decompressor = TileDecompressor(codec: codec)
                    var solidNanoseconds: UInt64 = 0, decodeNanoseconds: UInt64 = 0
                    var index = worker
                    while index < rects.count {
                        let rect = rects[index]
                        let rawCount = rect.width * rect.height * 4
                        let source = UnsafeRawBufferPointer(start: packed + index * cellBytes, count: sizes[index])
                        let destination = UnsafeMutableRawBufferPointer(start: unpacked + index * slot, count: rawCount + 1)
                        let cellStarted = MonotonicClock.now()
                        do {
                            switch encodings[index] {
                            case .solid:
                                try TileDecompressor.fillSolid(source, into: destination, pixels: rect.width * rect.height)
                                solidNanoseconds += MonotonicClock.now() - cellStarted
                            case .raw:
                                memcpy(destination.baseAddress!, source.baseAddress!, rawCount)
                            case .lz4, .lzfse:
                                try decompressor.decompress(source, into: destination, expected: rawCount)
                                decodeNanoseconds += MonotonicClock.now() - cellStarted
                            }
                        } catch {
                            failures.set()
                        }
                        index += workers
                    }
                    split.add(solid: solidNanoseconds, decode: decodeNanoseconds)
                }
                times.append(MonotonicClock.milliseconds(from: started, to: MonotonicClock.now()))
            }
            return times
        }
        // Byte for byte, against the frame.
        func matches(_ unpacked: UnsafeMutableRawPointer) -> Bool {
            guard !failures.isSet else { return false }
            let check = UnsafeMutableRawPointer.allocate(byteCount: cellBytes, alignment: 64)
            defer { check.deallocate() }
            for (index, rect) in rects.enumerated() {
                TileBytes.extract(rect, from: base, bytesPerRow: stride, into: check)
                if memcmp(check, unpacked + index * slot, rect.width * rect.height * 4) != 0 { return false }
            }
            return true
        }

        let ordinary = UnsafeMutableRawPointer.allocate(byteCount: rects.count * slot, alignment: 64)
        defer { ordinary.deallocate() }
        let decompressTimes = decompressAll(into: ordinary)
        var exact = matches(ordinary)
        // Thread time per repeat, summed over the threads: where the way back goes.
        let solidThreadMilliseconds = Double(split.solid) / 1_000_000 / Double(repeats)
        let decodeThreadMilliseconds = Double(split.decode) / 1_000_000 / Double(repeats)
        let compressedCells = (0..<rects.count).filter { encodings[$0] == .lz4 || encodings[$0] == .lzfse }.count
        let compressedRaw = (0..<rects.count).filter { encodings[$0] == .lz4 || encodings[$0] == .lzfse }.reduce(0) { $0 + rects[$1].width * rects[$1].height * 4 }

        var intoStaging: LatencySummary?
        var uploads: LatencySummary?
        if let gpu, let staging = gpu.staging(bytes: rects.count * slot) {
            intoStaging = LatencyStats.summary(decompressAll(into: staging.contents()))
            exact = exact && matches(staging.contents())
            uploads = gpu.upload(staging, rects: rects, cellBytes: slot, width: width, height: height, repeats: repeats)
        }
        let compress = LatencyStats.summary(compressTimes)
        let decompress = LatencyStats.summary(decompressTimes)
        return CaseResult(
            content: content, codec: codec, cell: cell, cells: rects.count, solidCells: solid, rawCells: raw,
            rawBytes: rawBytes, sentBytes: sentBytes, ratio: Double(rawBytes) / Double(max(sentBytes, 1)),
            compressMilliseconds: compress, compressMegabytesPerSecond: compress.map { Double(rawBytes) / 1000 / $0.p50 },
            decompressMilliseconds: decompress, decompressMegabytesPerSecond: decompress.map { Double(rawBytes) / 1000 / $0.p50 },
            decompressIntoGPUBufferMilliseconds: intoStaging,
            solidThreadMilliseconds: solidThreadMilliseconds,
            decodeThreadMilliseconds: decodeThreadMilliseconds,
            decodeMegabytesPerSecondPerThread: decodeThreadMilliseconds > 0 ? Double(compressedRaw) / 1000 / decodeThreadMilliseconds : nil,
            compressedCells: compressedCells,
            uploadMilliseconds: uploads, roundTripExact: exact
        )
    }

    // MARK: - The rest

    static func smallCellUpload(_ gpu: GPU, width: Int, height: Int, cell: Int) -> LatencySummary? {
        let bytes = cell * cell * 4
        guard let buffer = gpu.staging(bytes: bytes) else { return nil }
        memset(buffer.contents(), 0x7F, bytes)
        return gpu.upload(buffer, rects: [TileRect(x: 0, y: 0, width: cell, height: cell)], cellBytes: bytes, width: width, height: height, repeats: 30)
    }

    static func conversion(_ frame: CVPixelBuffer, repeats: Int, errors: inout [String]) -> LatencySummary? {
        let width = CVPixelBufferGetWidth(frame), height = CVPixelBufferGetHeight(frame)
        guard let converter = try? PixelConverter(),
              let output = PixelBuffers.makeBuffer(width: width, height: height, format: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
        else {
            errors.append("a conversão BGRA → 420v não foi criada")
            return nil
        }
        var times: [Double] = []
        for _ in 0..<repeats {
            let started = MonotonicClock.now()
            do {
                try converter.convert(frame, into: output)
            } catch {
                errors.append("conversão: \(error)")
                return nil
            }
            times.append(MonotonicClock.milliseconds(from: started, to: MonotonicClock.now()))
        }
        return LatencyStats.summary(times)
    }

    static func cpuRead(_ frame: CVPixelBuffer, repeats: Int) -> LatencySummary? {
        let bytes = CVPixelBufferGetDataSize(frame)
        let copy = UnsafeMutableRawPointer.allocate(byteCount: bytes, alignment: 64)
        defer { copy.deallocate() }
        var times: [Double] = []
        for _ in 0..<repeats {
            let started = MonotonicClock.now()
            CVPixelBufferLockBaseAddress(frame, .readOnly)
            if let base = CVPixelBufferGetBaseAddress(frame) { memcpy(copy, base, bytes) }
            CVPixelBufferUnlockBaseAddress(frame, .readOnly)
            times.append(MonotonicClock.milliseconds(from: started, to: MonotonicClock.now()))
        }
        return LatencyStats.summary(times)
    }

    static func printTable(_ report: Report) {
        func ms(_ value: Double?) -> String { value.map { String(format: "%.1f", $0) } ?? "—" }
        Output.line("lossless-bench \(report.probeVersion) · \(report.architecture) · \(report.device ?? "sem GPU") · \(report.threads) núcleos · \(report.width)×\(report.height) · \(report.repeats) repetições")
        Output.line("conteúdo  codec  pedaço  sólidos  brutos   taxa   comprimir ms (MB/s)   descomprimir ms (MB/s)   no buffer da GPU ms   GPU ms   exato")
        for item in report.cases {
            Output.line([
                item.content.padding(toLength: 8, withPad: " ", startingAt: 0),
                item.codec.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0),
                String(item.cell).padding(toLength: 7, withPad: " ", startingAt: 0),
                "\(item.solidCells)/\(item.cells)".padding(toLength: 8, withPad: " ", startingAt: 0),
                String(item.rawCells).padding(toLength: 7, withPad: " ", startingAt: 0),
                String(format: "%5.1f×", item.ratio),
                "  \(ms(item.compressMilliseconds?.p50)) (\(String(format: "%.0f", item.compressMegabytesPerSecond ?? 0)))".padding(toLength: 22, withPad: " ", startingAt: 0),
                "\(ms(item.decompressMilliseconds?.p50)) (\(String(format: "%.0f", item.decompressMegabytesPerSecond ?? 0)))".padding(toLength: 25, withPad: " ", startingAt: 0),
                ms(item.decompressIntoGPUBufferMilliseconds?.p50).padding(toLength: 21, withPad: " ", startingAt: 0),
                ms(item.uploadMilliseconds?.p50).padding(toLength: 9, withPad: " ", startingAt: 0),
                item.roundTripExact ? "sim" : "NÃO",
            ].joined(separator: " "))
        }
        Output.line("Tempo de thread da volta, por repetição: cor sólida · descompressão (MB/s por thread)")
        for item in report.cases where item.compressedCells > 0 {
            Output.line("  \(item.content) \(item.codec.rawValue) \(item.cell): \(ms(item.solidThreadMilliseconds)) ms · \(ms(item.decodeThreadMilliseconds)) ms em \(item.compressedCells) pedaços (\(String(format: "%.0f", item.decodeMegabytesPerSecondPerThread ?? 0)))")
        }
        Output.line("Um pedaço de \(report.smallCell ?? 0) px para a GPU: p50 \(ms(report.smallCellUploadMilliseconds?.p50)) ms, p95 \(ms(report.smallCellUploadMilliseconds?.p95)) ms")
        Output.line("BGRA → 420v do quadro inteiro: p50 \(ms(report.conversionMilliseconds?.p50)) ms, p95 \(ms(report.conversionMilliseconds?.p95)) ms")
        Output.line("Leitura do quadro BGRA pela CPU: p50 \(ms(report.cpuReadMilliseconds?.p50)) ms, p95 \(ms(report.cpuReadMilliseconds?.p95)) ms")
        for error in report.errors { Output.error("ATENÇÃO: \(error)") }
    }
}

/// Thread time of the way back, by kind of cell, summed over the workers.
private final class TimeSplit: @unchecked Sendable {
    private let lock = NSLock()
    private(set) var solid: UInt64 = 0
    private(set) var decode: UInt64 = 0

    func add(solid: UInt64, decode: UInt64) {
        lock.withLock {
            self.solid += solid
            self.decode += decode
        }
    }
}

/// Set from any worker when a cell does not come back.
private final class FailureFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func set() { lock.withLock { value = true } }
    var isSet: Bool { lock.withLock { value } }
}

/// The GPU side: a staging buffer the CPU writes the cells into, and a private texture of the
/// frame's size they are copied to, like the receiver's persistent texture would be (#19).
@MainActor
final class GPU {
    let device: MTLDevice
    let queue: MTLCommandQueue

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
    }

    /// Shared and cached: the decompressors read back what they just wrote (LZ4 copies repeats from
    /// its own output), which write-combined memory makes very slow.
    func staging(bytes: Int) -> MTLBuffer? {
        device.makeBuffer(length: bytes, options: [.storageModeShared])
    }

    /// Copies each cell (`cellBytes` apart in `buffer`) into a texture; the GPU time, `repeats` times.
    func upload(_ buffer: MTLBuffer, rects: [TileRect], cellBytes: Int, width: Int, height: Int, repeats: Int) -> LatencySummary? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.storageMode = .private
        descriptor.usage = [.shaderRead, .renderTarget]
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        var times: [Double] = []
        for _ in 0..<repeats {
            guard let commands = queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else { return nil }
            for (index, rect) in rects.enumerated() {
                blit.copy(
                    from: buffer, sourceOffset: index * cellBytes, sourceBytesPerRow: rect.width * 4, sourceBytesPerImage: rect.width * rect.height * 4,
                    sourceSize: MTLSize(width: rect.width, height: rect.height, depth: 1),
                    to: texture, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: rect.x, y: rect.y, z: 0)
                )
            }
            blit.endEncoding()
            let started = MonotonicClock.now()
            commands.commit()
            commands.waitUntilCompleted()
            times.append(MonotonicClock.milliseconds(from: started, to: MonotonicClock.now()))
        }
        return LatencyStats.summary(times)
    }
}
