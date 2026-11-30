import CoreVideo
import Foundation
import SyntheticFrames
import TwoDisplaysKit

/// `encode`, `decode` and `stream`: proof of concept of the codec (issue #3).
@MainActor
enum CodecCommands {
    /// Port of `decode --listen` when none is given.
    nonisolated static let defaultDecodePort: UInt16 = 47_812
    nonisolated static let decodeRole = "decode"

    /// One line of the matrix: codec, encoder, size, tiles, bitrate.
    struct Choice {
        var codec: VideoCodec
        var lowLatency: Bool
        var width: Int
        var height: Int
        var tiles: Int
        var megabits: Double
        var input: PixelInput = .bgra

        var configuration: EncoderConfiguration {
            EncoderConfiguration(codec: codec, width: width, height: height, megabits: megabits, lowLatency: lowLatency, input: input)
        }

        /// "hevc-ll-4096x2304-2faixas-25M", with "-420v" for that input.
        var fileStem: String {
            "\(codec.rawValue)-\(lowLatency ? "ll" : "normal")-\(width)x\(height)\(tiles > 1 ? "-\(tiles)faixas" : "")-\(EncoderSettings.number(megabits))M\(input == .bgra ? "" : "-\(input.label)")"
        }
    }

    /// The matrix of issue #3: 3 encoders × 3 sizes × 2 bitrates.
    static func matrix(megabits: [Double]) -> [Choice] {
        let encoders: [(VideoCodec, Bool)] = [(.hevc, false), (.hevc, true), (.h264, true)]
        let sizes: [(Int, Int, Int)] = [(4096, 2304, 1), (3840, 2160, 1), (4096, 2304, 2)]
        return encoders.flatMap { codec, lowLatency in
            sizes.flatMap { width, height, tiles in
                megabits.map { Choice(codec: codec, lowLatency: lowLatency, width: width, height: height, tiles: tiles, megabits: $0) }
            }
        }
    }

    static var defaultStreamsFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("2Displays/probe/streams", isDirectory: true)
    }

    // MARK: - encode

    static let choiceValues: Set<String> = ["--codec", "--mode", "--size", "--tiles", "--mbps", "--input"]
    static let encodeFlags: Set<String> = ["--json"]
    static let encodeValues: Set<String> = choiceValues.union(["--seconds", "--output"])

    static func encode(_ options: Options) -> Int32 {
        guard let parsed = parseCommon(options, flags: encodeFlags, values: encodeValues) else { return ExitCode.usage }
        let seconds: Double
        if let text = options.value("--seconds") {
            guard let value = NetCommands.parseSeconds(text, allowZero: false), value <= 120 else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 120")
                return ExitCode.usage
            }
            seconds = value
        } else {
            seconds = 10
        }
        guard let choices = parseChoices(options, matrixWhenEmpty: true) else { return ExitCode.usage }
        let folder = options.value("--output").map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath, isDirectory: true) } ?? defaultStreamsFolder
        let json = parsed.json

        let stop = StopSignal()
        let results = AsyncBridge.run(stop: stop) { () -> [EncodeResult] in
            var results: [EncodeResult] = []
            var sources: [String: SyntheticFrameSource] = [:]
            for choice in choices {
                if Task.isCancelled { break }
                let frames = max(1, Int(seconds * 60))
                let key = "\(choice.width)x\(choice.height)"
                let source = sources[key] ?? SyntheticFrameSource(width: choice.width, height: choice.height, scrollFrames: frames / 2)
                sources[key] = source
                Output.error("Codificando \(choice.configuration.label)\(choice.tiles > 1 ? " em \(choice.tiles) faixas" : "")…")

                var writers: [StreamFile.Writer] = []
                var result: EncodeResult
                do {
                    for tile in 0..<choice.tiles {
                        let name = choice.fileStem + (choice.tiles > 1 ? "-faixa\(tile)" : "") + "." + StreamFile.fileExtension
                        writers.append(try StreamFile.Writer(url: folder.appendingPathComponent(name)))
                    }
                    result = await EncodeBenchmark.run(
                        configuration: choice.configuration, tiles: choice.tiles, frames: frames, scrollFrames: frames / 2,
                        provider: { index, rect, buffer in source.write(frame: index, region: rect, into: buffer) },
                        onFrame: { tiled in
                            for (writer, frame) in zip(writers, tiled.frames) { try writer.append(frame) }
                        }
                    )
                    result.files = writers.map(\.url.lastPathComponent)
                } catch {
                    result = .failure(choice.configuration, tiles: choice.tiles, error: String(describing: error))
                }
                for writer in writers { try? writer.close() }
                if !json { CodecReportPrinter.print(result) }
                results.append(result)
            }
            return results
        }
        guard let results else {
            Output.error("Interrompido.")
            return ExitCode.checkFailed
        }
        // The summary stays next to the streams.
        if let data = try? CodecReportPrinter.encoder.encode(results) {
            try? data.write(to: folder.appendingPathComponent("encode.json"))
        }
        if json { Output.json(results) } else { Output.line("Streams e encode.json em \(folder.path)") }
        return results.contains { $0.error != nil } ? ExitCode.checkFailed : ExitCode.ok
    }

    // MARK: - decode

    static let decodeFlags: Set<String> = ["--json", "--allow-sw", "--no-pace", "--listen", "--no-bonjour", "--once"]
    static let decodeValues: Set<String> = ["--dir", "--port", "--seconds"]

    static func decode(_ options: Options) -> Int32 {
        guard let parsed = parseCommon(options, flags: decodeFlags, values: decodeValues) else { return ExitCode.usage }
        let requireHardware = !options.flag("--allow-sw")
        if options.flag("--listen") {
            guard options.positionals(allowedValues: decodeValues).isEmpty, options.value("--dir") == nil else {
                Output.usageError("--listen não recebe arquivos")
                return ExitCode.usage
            }
            return listen(options, requireHardware: requireHardware)
        }

        var groups: [[URL]] = []
        let files = options.positionals(allowedValues: decodeValues).map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) }
        if let dir = options.value("--dir") {
            guard files.isEmpty else {
                Output.usageError("use --dir ou arquivos, não os dois")
                return ExitCode.usage
            }
            let folder = URL(fileURLWithPath: (dir as NSString).expandingTildeInPath, isDirectory: true)
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder.path) else {
                Output.error("Pasta não encontrada: \(folder.path)")
                return ExitCode.checkFailed
            }
            groups = groupTiles(names.filter { $0.hasSuffix("." + StreamFile.fileExtension) }.sorted()).map { $0.map { folder.appendingPathComponent($0) } }
        } else if !files.isEmpty {
            groups = [files]
        }
        guard !groups.isEmpty else {
            Output.usageError("decode precisa de arquivos .\(StreamFile.fileExtension), de --dir ou de --listen")
            return ExitCode.usage
        }

        let pace = !options.flag("--no-pace")
        let stop = StopSignal()
        let streams = groups
        let results = AsyncBridge.run(stop: stop) { () -> [DecodeResult] in
            var results: [DecodeResult] = []
            for group in streams {
                if Task.isCancelled { break }
                let names = group.map(\.lastPathComponent)
                Output.error("Decodificando \(names.joined(separator: " + "))…")
                var result: DecodeResult
                do {
                    let tracks = try group.map { try StreamFile.read($0) }
                    result = await DecodeBenchmark.run(tracks: tracks, files: names, requireHardware: requireHardware, pace: pace)
                } catch {
                    result = .failure(files: names, tiles: group.count, requireHardware: requireHardware, error: String(describing: error))
                }
                if !parsed.json { CodecReportPrinter.print(result) }
                results.append(result)
            }
            return results
        }
        guard let results else {
            Output.error("Interrompido.")
            return ExitCode.checkFailed
        }
        if parsed.json { Output.json(results) }
        let failed = results.contains { !$0.errors.isEmpty || $0.framesDecoded < $0.frames || $0.frames == 0 }
        return failed ? ExitCode.checkFailed : ExitCode.ok
    }

    /// Puts "x-faixa0.tlxv" and "x-faixa1.tlxv" together; other files stand alone.
    static func groupTiles(_ names: [String]) -> [[String]] {
        var groups: [String: [String]] = [:]
        var order: [String] = []
        for name in names {
            let stem = name.replacingOccurrences(of: "." + StreamFile.fileExtension, with: "")
            let key = stem.range(of: #"-faixa\d+$"#, options: .regularExpression).map { String(stem[..<$0.lowerBound]) } ?? stem
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(name)
        }
        return order.map { groups[$0]!.sorted() }
    }

    static func listen(_ options: Options, requireHardware: Bool) -> Int32 {
        guard let port = NetCommands.parsePort(options.value("--port") ?? String(defaultDecodePort)) else {
            Output.usageError("--port precisa de um número de 0 a 65535")
            return ExitCode.usage
        }
        var seconds: Double?
        if let text = options.value("--seconds") {
            guard let value = NetCommands.parseSeconds(text, allowZero: false) else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 3600")
                return ExitCode.usage
            }
            seconds = value
        }
        let advertise = !options.flag("--no-bonjour")
        let once = options.flag("--once")
        let listener: MessageListener
        do {
            listener = try MessageListener(options: .init(port: port, advertise: advertise, serviceName: "2Displays decodificação", role: decodeRole))
        } catch let error as TestEnvironmentError {
            Output.error("Recusado: \(error)")
            return ExitCode.refused
        } catch {
            Output.error("Não foi possível escutar: \(error)")
            return ExitCode.checkFailed
        }

        let stop = StopSignal()
        let sessions = StreamSessions()
        let started = AsyncBridge.run(stop: stop) { () -> Result<UInt16, Error> in
            do {
                return .success(try await listener.start { connection in
                    let receiver = StreamReceiver(connection: connection, options: .init(requireHardware: requireHardware)) { NetCommands.hello(.listener) }
                    sessions.begin(receiver)
                    receiver.run { summary in sessions.end(receiver, summary) }
                })
            } catch {
                return .failure(error)
            }
        }
        guard case .success(let boundPort) = started else {
            if case .failure(let error) = started { Output.error("Não foi possível escutar: \(error)") }
            listener.cancel()
            return ExitCode.checkFailed
        }
        Output.line("Escutando na porta \(boundPort)" + (advertise ? " (Bonjour \(TransportPolicy.serviceType), role=\(decodeRole))." : ", sem Bonjour."))
        Output.line(once ? "Encerra depois da primeira sessão. Ctrl+C encerra antes." : "Ctrl+C encerra.")
        stop.wait(timeout: seconds ?? .greatestFiniteMagnitude) { once && sessions.endedCount > 0 }
        listener.cancel()
        sessions.cancelAll()
        StopSignal().wait(timeout: 2) { sessions.activeCount == 0 }
        Output.line("Encerrado: \(sessions.endedCount) sessão(ões).")
        return ExitCode.ok
    }

    // MARK: - stream

    static let streamFlags: Set<String> = ["--json"]
    static let streamValues: Set<String> = choiceValues.union(["--host", "--port", "--seconds"])

    static func stream(_ options: Options) -> Int32 {
        guard let parsed = parseCommon(options, flags: streamFlags, values: streamValues) else { return ExitCode.usage }
        guard let choices = parseChoices(options, matrixWhenEmpty: false), choices.count == 1, let choice = choices.first else { return ExitCode.usage }
        var seconds = 20.0
        if let text = options.value("--seconds") {
            guard let value = NetCommands.parseSeconds(text, allowZero: false), value <= 600 else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 600")
                return ExitCode.usage
            }
            seconds = value
        }
        guard let port = NetCommands.parsePort(options.value("--port") ?? String(defaultDecodePort)), port != 0 else {
            Output.usageError("--port precisa de um número de 1 a 65535")
            return ExitCode.usage
        }
        let host = options.value("--host")
        do {
            if let host { try TransportPolicy.checkHost(host) } else { try TestEnvironment.refuseInTests("o Bonjour da rede da casa") }
        } catch {
            Output.error("Recusado: \(error)")
            return ExitCode.refused
        }

        let configuration = LiveStreamConfiguration(encoder: choice.configuration, tiles: choice.tiles, seconds: seconds)
        let frames = Int(seconds * 60)
        let sender = NetCommands.hello(.sender)
        let stop = StopSignal()
        let outcome = AsyncBridge.run(stop: stop) { () -> Result<LiveStreamReport, Error> in
            do {
                let source = SyntheticFrameSource(width: choice.width, height: choice.height, scrollFrames: frames / 2)
                let connection: MessageConnection
                if let host {
                    Output.error("Conectando a \(host):\(port)…")
                    connection = try MessageConnection.connect(host: host, port: port)
                } else {
                    Output.error("Procurando \(TransportPolicy.serviceType) (role=\(decodeRole)) no Bonjour…")
                    let found = try await ServiceBrowser.find(role: decodeRole)
                    Output.error("Encontrado: \(found.name)")
                    connection = try MessageConnection.connect(to: found.endpoint)
                }
                let report = await LiveStreamSender(configuration: configuration).run(
                    connection: connection, sender: sender,
                    provider: { index, rect, buffer in source.write(frame: index, region: rect, into: buffer) },
                    progress: { Output.error($0) }
                )
                return .success(report)
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let report):
            if parsed.json { Output.json(report) } else { CodecReportPrinter.print(report) }
            if let error = report.error { Output.error("FALHOU na fase \(report.failedPhase ?? "?"): \(error)") }
            return report.passed ? ExitCode.ok : ExitCode.checkFailed
        case .failure(let error):
            Output.error("FALHOU: \(error)")
            return ExitCode.checkFailed
        case nil:
            Output.error("Interrompido.")
            return ExitCode.checkFailed
        }
    }

    // MARK: - Parsing

    struct Common {
        var json: Bool
    }

    static func parseCommon(_ options: Options, flags: Set<String>, values: Set<String>) -> Common? {
        let unknown = options.unknown(allowedFlags: flags, allowedValues: values).filter { $0.hasPrefix("-") }
        guard unknown.isEmpty else {
            Output.usageError("Opção desconhecida: \(unknown.joined(separator: " "))")
            return nil
        }
        if let option = options.missingValue(values) {
            Output.usageError("\(option) precisa de um valor")
            return nil
        }
        return Common(json: options.flag("--json"))
    }

    /// One configuration from the options, or the whole matrix when none is given (`encode`).
    static func parseChoices(_ options: Options, matrixWhenEmpty: Bool) -> [Choice]? {
        var megabits: [Double] = [25, 50]
        if let text = options.value("--mbps") {
            let values = text.split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard !values.isEmpty, values.allSatisfy({ ($0 ?? 0) > 0 && ($0 ?? 0) <= 400 }) else {
                Output.usageError("--mbps precisa de números de 1 a 400 separados por vírgula (ex.: 25,50)")
                return nil
            }
            megabits = values.compactMap { $0 }
        }
        let given = choiceValues.subtracting(["--mbps"]).contains { options.value($0) != nil }
        if !given && matrixWhenEmpty { return matrix(megabits: megabits) }

        guard let codec = VideoCodec(rawValue: options.value("--codec") ?? "hevc") else {
            Output.usageError("--codec precisa ser hevc ou h264")
            return nil
        }
        // The normal encoder is the default: the only one that keeps 60 fps on the M2 (#3).
        let mode = options.value("--mode") ?? "normal"
        guard ["low-latency", "normal"].contains(mode) else {
            Output.usageError("--mode precisa ser low-latency ou normal")
            return nil
        }
        let sizeText = options.value("--size") ?? "4096x2304"
        let parts = sizeText.lowercased().split(separator: "x").compactMap { Int($0) }
        guard parts.count == 2, (64...8192).contains(parts[0]), (64...8192).contains(parts[1]), parts[0] % 2 == 0, parts[1] % 2 == 0 else {
            Output.usageError("--size precisa ser LARGURAxALTURA com números pares de 64 a 8192 (ex.: 4096x2304)")
            return nil
        }
        guard let tiles = Int(options.value("--tiles") ?? "1"), (1...4).contains(tiles), parts[0] / tiles >= 64 else {
            Output.usageError("--tiles precisa ser de 1 a 4")
            return nil
        }
        let inputs: [String: PixelInput] = ["bgra": .bgra, "420v": .yuv420v]
        guard let input = inputs[options.value("--input") ?? "bgra"] else {
            Output.usageError("--input precisa ser bgra ou 420v")
            return nil
        }
        let list = matrixWhenEmpty ? megabits : [megabits[0]]
        return list.map { Choice(codec: codec, lowLatency: mode == "low-latency", width: parts[0], height: parts[1], tiles: tiles, megabits: $0, input: input) }
    }
}

/// Sessions of `decode --listen`, from the connection queues. Only greeted ones count.
final class StreamSessions: @unchecked Sendable {
    private let lock = NSLock()
    private var active: [ObjectIdentifier: StreamReceiver] = [:]
    private var ended = 0

    var endedCount: Int { lock.withLock { ended } }
    var activeCount: Int { lock.withLock { active.count } }

    func begin(_ receiver: StreamReceiver) {
        lock.withLock { active[ObjectIdentifier(receiver)] = receiver }
    }

    func end(_ receiver: StreamReceiver, _ summary: StreamReceiver.Summary) {
        lock.withLock {
            active[ObjectIdentifier(receiver)] = nil
            if summary.greeted { ended += 1 }
        }
        guard summary.greeted else { return }
        if let report = summary.report, let decoder = report.decoder {
            let hardware = decoder.usingHardware.map { $0 ? "sim" : "não" } ?? "?"
            let p50 = decoder.decodeMilliseconds.map { String(format: "%.1f", $0.p50) } ?? "?"
            Output.line("Sessão encerrada por \(summary.path?.label ?? "?"): \(decoder.framesDecoded) quadros decodificados, hardware \(hardware), decodificação p50 \(p50) ms, \(decoder.errors.count) erros.")
        } else {
            Output.line("Sessão encerrada por \(summary.path?.label ?? "?") sem vídeo completo\(summary.error.map { " (\($0))" } ?? "").")
        }
    }

    func cancelAll() {
        lock.withLock { Array(active.values) }.forEach { $0.cancel() }
    }
}
