import CoreVideo
import Foundation
import SyntheticFrames
import TwoDisplaysKit
import TwoDisplaysReceiverCore

/// `session-listen` (iMac) and `session-send` (MacBook): the apps' video session (#9) between the
/// two Macs with synthetic frames instead of the capture, and the receiver drawing off screen at
/// 60 Hz instead of on the iMac's screen. Neither screen is touched.
@MainActor
enum SessionCommands {
    nonisolated static let defaultPort: UInt16 = 47_814
    /// Not the receiver app's role: the sender app never lists the probe.
    nonisolated static let role = "session-probe"

    // MARK: - session-listen

    static let listenFlags: Set<String> = ["--no-bonjour", "--once"]
    static let listenValues: Set<String> = ["--port", "--seconds"]

    static func listen(_ options: Options) -> Int32 {
        guard CodecCommands.parseCommon(options, flags: listenFlags, values: listenValues) != nil else { return ExitCode.usage }
        guard let port = NetCommands.parsePort(options.value("--port") ?? String(defaultPort)) else {
            Output.usageError("--port precisa de um número de 0 a 65535")
            return ExitCode.usage
        }
        var seconds = Double.greatestFiniteMagnitude
        if let text = options.value("--seconds") {
            guard let value = NetCommands.parseSeconds(text, allowZero: false) else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 3600")
                return ExitCode.usage
            }
            seconds = value
        }
        let advertise = !options.flag("--no-bonjour")
        let once = options.flag("--once")
        let renderer: MetalRenderer
        let listener: MessageListener
        do {
            renderer = try MetalRenderer()
            listener = try MessageListener(options: .init(port: port, advertise: advertise, serviceName: "2Displays sessão de teste", role: role))
        } catch let error as TestEnvironmentError {
            Output.error("Recusado: \(error)")
            return ExitCode.refused
        } catch {
            Output.error("FALHOU: \(error)")
            return ExitCode.checkFailed
        }

        let sessions = ProbeSessions(renderer: renderer)
        let stop = StopSignal()
        let started = AsyncBridge.run(stop: stop) { () -> Result<UInt16, Error> in
            do {
                return .success(try await listener.start { connection in sessions.accept(connection) })
            } catch {
                return .failure(error)
            }
        }
        guard case .success(let bound) = started else {
            if case .failure(let error) = started { Output.error("Não foi possível escutar: \(error)") }
            listener.cancel()
            return ExitCode.checkFailed
        }
        Output.line("Escutando na porta \(bound)" + (advertise ? " (Bonjour \(TransportPolicy.serviceType), role=\(role))." : ", sem Bonjour.") + " Metal: \(renderer.deviceName).")
        Output.line(once ? "Encerra depois da primeira sessão. Ctrl+C encerra antes." : "Ctrl+C encerra.")
        stop.wait(timeout: seconds) { once && sessions.endedCount > 0 }
        listener.cancel()
        sessions.cancelAll()
        StopSignal().wait(timeout: 3) { sessions.activeCount == 0 }
        Output.line("Encerrado: \(sessions.endedCount) sessão(ões).")
        return ExitCode.ok
    }

    // MARK: - session-send

    static let sendFlags: Set<String> = ["--json", "--lossless"]
    static let sendValues: Set<String> = ["--host", "--port", "--seconds", "--mbps", "--size", "--via"]

    static func send(_ options: Options) -> Int32 {
        guard let parsed = CodecCommands.parseCommon(options, flags: sendFlags, values: sendValues) else { return ExitCode.usage }
        var seconds = 20.0
        if let text = options.value("--seconds") {
            guard let value = NetCommands.parseSeconds(text, allowZero: false), value <= 600 else {
                Output.usageError("--seconds precisa de um número maior que 0 e até 600")
                return ExitCode.usage
            }
            seconds = value
        }
        var megabits = EncoderConfiguration.phase1.megabits
        if let text = options.value("--mbps") {
            guard let value = Double(text), value > 0, value <= 400 else {
                Output.usageError("--mbps precisa de um número de 1 a 400")
                return ExitCode.usage
            }
            megabits = value
        }
        guard let port = NetCommands.parsePort(options.value("--port") ?? String(defaultPort)), port != 0 else {
            Output.usageError("--port precisa de um número de 1 a 65535")
            return ExitCode.usage
        }
        let host = options.value("--host")
        guard let route = NetCommands.parseRoute(options) else {
            Output.usageError("--via precisa ser cabo ou qualquer")
            return ExitCode.usage
        }
        do {
            if let host { try TransportPolicy.checkHost(host) } else { try TestEnvironment.refuseInTests("o Bonjour da rede da casa") }
        } catch {
            Output.error("Recusado: \(error)")
            return ExitCode.refused
        }

        let sizeText = options.value("--size") ?? "4096x2304"
        let size = sizeText.lowercased().split(separator: "x").compactMap { Int($0) }
        guard size.count == 2, (64...4096).contains(size[0]), (64...2304).contains(size[1]), size[0] % 2 == 0, size[1] % 2 == 0 else {
            Output.usageError("--size precisa ser LARGURAxALTURA com números pares, até 4096x2304")
            return ExitCode.usage
        }
        var configuration = EncoderConfiguration.phase1
        configuration.megabits = megabits
        configuration.width = size[0]
        configuration.height = size[1]
        let lossless = options.flag("--lossless")
        // Lossless (#19): BGRA frames that say what changed, like the capture.
        if lossless { configuration.input = .bgra }
        let encoder = configuration
        let duration = seconds
        let frames = Int(seconds * encoder.frameRate)
        let stop = StopSignal()
        let outcome = AsyncBridge.run(stop: stop) { () -> Result<SessionSummary, Error> in
            do {
                let connection: MessageConnection
                if let host {
                    Output.error("Conectando a \(host):\(port)…")
                    connection = try MessageConnection.connect(host: host, port: port, route: route)
                } else {
                    Output.error("Procurando \(TransportPolicy.serviceType) (role=\(role)) no Bonjour…")
                    let found = try await ServiceBrowser.find(role: role, route: route)
                    let interface = route == .cable ? found.cableInterface : nil
                    Output.error("Encontrado: \(found.name) (\(route.label)\(interface.map { ", \($0.name)" } ?? ""))")
                    connection = try MessageConnection.connect(to: found.endpoint, route: route, interface: interface)
                }
                let capture = SyntheticCaptureSource(width: encoder.width, height: encoder.height, input: encoder.input, frames: frames, reportsDamage: lossless)
                let sender = try VideoSessionSender(configuration: .init(encoder: encoder, mode: lossless ? .lossless : .video), connection: connection, hello: NetCommands.hello(.sender))
                let ended = SummaryBox()
                Output.error("\(lossless ? "Sem perdas \(encoder.width)×\(encoder.height)" : encoder.label) por \(String(format: "%g", duration)) s, quadros sintéticos…")
                try await sender.start(source: capture, onSnapshot: { snapshot in
                    Output.error(SessionCommands.line(snapshot))
                }, onEnd: { ended.set($0) })
                // The frames, then a moment for the last reports (lossless: and the check of the still screen).
                while capture.delivered < frames && ended.value == nil && !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(50))
                }
                try? await Task.sleep(for: .seconds(lossless ? 3 : 1.5))
                await sender.stop(reason: "fim da medição")
                guard let summary = ended.value else { throw SessionError.unexpected("a sessão não terminou") }
                return .success(summary)
            } catch {
                return .failure(error)
            }
        }
        switch outcome {
        case .success(let summary):
            if parsed.json { Output.json(summary) } else { printSummary(summary) }
            var passed = summary.receiver?.video != nil && summary.framesSent > 0 && summary.receiverErrors.isEmpty
            // Lossless: the receiver's picture must have matched the sender's, cell for cell.
            if lossless { passed = passed && (summary.verify?.exact ?? 0) > 0 && summary.verify?.mismatchedCells == 0 }
            return passed ? ExitCode.ok : ExitCode.checkFailed
        case .failure(let error):
            Output.error("FALHOU: \(error)")
            return ExitCode.checkFailed
        case nil:
            Output.error("Interrompido.")
            return ExitCode.checkFailed
        }
    }

    nonisolated static func line(_ snapshot: SessionSnapshot) -> String {
        var parts = [String(format: "%5.1f s", snapshot.seconds), "\(snapshot.framesSent) enviados", String(format: "%.1f Mbps", snapshot.megabits)]
        if let p50 = snapshot.captureToDisplayedP50, let p95 = snapshot.captureToDisplayedP95 {
            parts.append(String(format: "captura → tela p50 %.0f · p95 %.0f ms", p50, p95))
        }
        if snapshot.framesDropped > 0 { parts.append("\(snapshot.framesDropped) descartados") }
        parts.append("fila \(snapshot.queuedBytes / 1024) KiB")
        return parts.joined(separator: " · ")
    }

    /// The whole session, for `session-send` and `session-report`.
    static func printSummary(_ summary: SessionSummary) {
        Output.line("Interface: \(summary.path?.label ?? "?")")
        if summary.mode == .lossless {
            Output.line("Sem perdas, \(summary.offer.width)×\(summary.offer.height), células de \(summary.offer.cell ?? 0) px, \(NetReportPrinter.number(summary.seconds)) s (\"quadros\" abaixo são mensagens de pedaços)")
        } else {
            Output.line("\(summary.encoder.label), \(NetReportPrinter.number(summary.seconds)) s")
        }
        if let verify = summary.verify {
            let differing = verify.mismatchedCells == 0 ? "nenhuma célula diferente" : "\(verify.mismatchedCells) células diferentes em \(verify.cellsChecked)"
            Output.line("Pixel a pixel (tela parada): \(verify.answered) de \(verify.sent) conferências respondidas, \(verify.exact) exatas, \(differing)")
        }
        let dropped = summary.framesDropped.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }
        Output.line("Quadros: \(summary.framesCaptured) capturados, \(summary.framesSent) enviados, descartados \(dropped.isEmpty ? "0" : dropped.joined(separator: ", ")), \(summary.framesDecoded) decodificados, \(summary.framesDisplayed) na tela")
        Output.line(String(format: "Bitrate: %.1f Mbps enquanto enviava; fila máxima %d KiB", summary.megabitsWhileSending ?? 0, summary.peakQueuedBytes / 1024))
        for (name, value) in [("Captura → saída do codificador", summary.captureToEncoded), ("Captura → chegada", summary.captureToArrival), ("Captura → decodificado", summary.captureToDecoded), ("Captura → tela", summary.captureToDisplayed)] {
            guard let value else { continue }
            Output.line(String(format: "%@ (ms): mín %.1f · p50 %.1f · p95 %.1f · p99 %.1f · máx %.1f", name, value.min, value.p50, value.p95, value.p99, value.max))
        }
        if let clock = summary.clock { Output.line(String(format: "Relógio: erro de até %.1f ms", clock.uncertaintyMilliseconds)) }
        if !summary.receiverErrors.isEmpty { Output.error("Erros no receptor: \(summary.receiverErrors)") }
    }
}

final class SummaryBox: @unchecked Sendable {
    private let lock = NSLock()
    private var summary: SessionSummary?
    func set(_ value: SessionSummary) { lock.withLock { summary = value } }
    var value: SessionSummary? { lock.withLock { summary } }
}

/// The sessions of `session-listen`: each decoded frame waits in `LatestFrame`, and a 60 Hz timer
/// draws the newest off screen and reports it as displayed, like the receiver app's display link.
///
/// Lossless sessions (#19): every piece is copied into the receiver's GPU picture as it comes
/// (off screen), and the checks are answered by reading it back, as in the app.
final class ProbeSessions: @unchecked Sendable {
    /// The GPU picture of a lossless session, made when the offer is known.
    final class CanvasBox: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: LosslessCanvas?
        var canvas: LosslessCanvas? {
            get { lock.withLock { kept } }
            set { lock.withLock { kept = newValue } }
        }
    }

    private let renderer: MetalRenderer
    private let lock = NSLock()
    private var active: [ObjectIdentifier: (VideoSessionReceiver, DispatchSourceTimer)] = [:]
    private var ended = 0

    init(renderer: MetalRenderer) {
        self.renderer = renderer
    }

    var endedCount: Int { lock.withLock { ended } }
    var activeCount: Int { lock.withLock { active.count } }

    func accept(_ connection: MessageConnection) {
        let frames = LatestFrame<DecodedVideo>()
        let canvas = CanvasBox()
        let renderer = self.renderer
        let box = ReceiverRef()
        let receiver = VideoSessionReceiver(
            connection: connection, hello: { NetCommands.hello(.listener) },
            onStart: { offer, _ in
                guard offer.sessionMode == .lossless else { return }
                canvas.canvas = try? LosslessCanvas(renderer: renderer, size: offer.size)
            },
            onTiles: { tiles in
                guard let picture = canvas.canvas else { return }
                do {
                    try picture.apply(tiles)
                    box.receiver?.markDisplayed(sequence: tiles.sequence, at: MonotonicClock.now())
                } catch {
                    Output.error("Pedaço não aplicado: \(error)")
                }
            },
            onVerify: { request, reply in
                guard let picture = canvas.canvas else { return }
                try? picture.verify(request) { result in
                    Output.line("Conferência da tela parada: \(result.cells - result.mismatched) de \(result.cells) células iguais.")
                    reply(result)
                }
            },
            onDecoded: { frames.put($0) }
        )
        box.receiver = receiver
        let timer = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "local.2displays.session-listen.vsync", qos: .userInteractive))
        timer.schedule(deadline: .now(), repeating: 1.0 / 60, leeway: .microseconds(500))
        timer.setEventHandler { [weak receiver] in
            guard let video = frames.take(), let receiver else { return }
            if (try? renderer.render(video.image.buffer)) != nil {
                receiver.markDisplayed(sequence: video.sequence, at: MonotonicClock.now())
            }
        }
        lock.withLock { active[ObjectIdentifier(receiver)] = (receiver, timer) }
        timer.resume()
        receiver.run { [weak self] summary in self?.end(receiver, summary) }
    }

    private func end(_ receiver: VideoSessionReceiver, _ summary: VideoSessionReceiver.Summary) {
        let entry = lock.withLock { () -> (VideoSessionReceiver, DispatchSourceTimer)? in
            defer {
                active[ObjectIdentifier(receiver)] = nil
                if summary.greeted { ended += 1 }
            }
            return active[ObjectIdentifier(receiver)]
        }
        entry?.1.cancel()
        guard summary.greeted else { return }
        Output.line("Sessão encerrada por \(summary.path?.label ?? "?"): \(summary.framesDecoded) decodificados, \(summary.framesDisplayed) desenhados, \(summary.keyframeRequests) pedidos de keyframe, \(summary.errors.count) erros\(summary.error.map { " (\($0))" } ?? "").")
    }

    func cancelAll() {
        lock.withLock { active.values.map(\.0) }.forEach { $0.cancel() }
    }
}

/// Lets the receiver's callbacks reach the receiver itself, created after them.
final class ReceiverRef: @unchecked Sendable {
    weak var receiver: VideoSessionReceiver?
}
