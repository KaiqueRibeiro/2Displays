import AppKit
import CoreGraphics
import TwoDisplaysKit
import TwoDisplaysSenderCore

/// What the sender app does: lists the receivers on Bonjour and, when the owner picks one by name
/// and connects, creates the virtual display, captures it and streams it. Disconnecting (or the
/// session ending) stops the capture, removes the virtual display and saves the session summary.
@MainActor
final class SenderController {
    enum Phase {
        case idle
        case connecting
        case running
        case stopping
    }

    struct Callbacks {
        var receivers: ([String]) -> Void
        var phase: (Phase) -> Void
        var status: (String) -> Void
        var stats: (String) -> Void
    }

    private(set) var phase = Phase.idle {
        didSet { callbacks.phase(phase) }
    }

    private let callbacks: Callbacks
    private var found: [ServiceBrowser.Found] = []
    private var watcher: ServiceWatcher?
    private var display: VirtualDisplayController?
    private var capture: ScreenCaptureSource?
    private var session: VideoSessionSender?
    private var receiverName: String?
    private let log = Log.logger("sender")

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
    }

    func startWatching() {
        do {
            let watcher = try ServiceWatcher(role: TransportPolicy.receiverRole)
            watcher.start { [weak self] found in
                Task { @MainActor in self?.update(found) }
            }
            self.watcher = watcher
        } catch {
            callbacks.status("Não foi possível procurar receptores: \(error).")
        }
    }

    private func update(_ found: [ServiceBrowser.Found]) {
        self.found = found
        callbacks.receivers(found.map(\.name))
    }

    /// Connects to the receiver named `name`, the one the owner picked. Never to another.
    func connect(to name: String?) async {
        guard phase == .idle else { return }
        guard let target = ReceiverSelection.target(among: found, name: \.name, chosen: name) else {
            callbacks.status(name == nil ? "Escolha um receptor da lista." : "O receptor “\(name!)” não está mais na rede (ou há dois com esse nome).")
            return
        }
        guard ScreenCaptureSource.hasPermission else {
            ScreenCaptureSource.requestPermission()
            callbacks.status("Falta a permissão de Gravação de Tela. Em Ajustes do Sistema → Privacidade e Segurança → Gravação de Tela e Áudio do Sistema, ligue o 2Displays. Depois, abra o 2Displays de novo e conecte.")
            return
        }

        phase = .connecting
        receiverName = target.name
        callbacks.stats("")
        callbacks.status("Criando o monitor virtual…")
        let display = VirtualDisplayController()
        let displayID: CGDirectDisplayID
        do {
            displayID = try display.start()
        } catch {
            callbacks.status("O monitor virtual não foi criado: \(error)")
            phase = .idle
            return
        }
        display.onTermination = { [weak self] in
            Task { await self?.disconnect(reason: "o macOS desligou o monitor virtual") }
        }
        self.display = display

        callbacks.status("Conectando a \(target.name)…")
        let encoder = EncoderConfiguration.phase1
        let capture = ScreenCaptureSource(displayID: displayID, settings: CaptureSettings(for: encoder))
        capture.onStop = { [weak self] reason in
            Task { @MainActor in await self?.disconnect(reason: "a captura parou (\(reason))") }
        }
        self.capture = capture
        do {
            let connection = try MessageConnection.connect(to: target.endpoint)
            let session = try VideoSessionSender(configuration: .init(encoder: encoder), connection: connection, hello: .app(.sender))
            self.session = session
            try await session.start(
                source: capture,
                onSnapshot: { [weak self] snapshot in Task { @MainActor in self?.show(snapshot) } },
                onEnd: { [weak self] summary in
                    // Written right here, while the session ends: ⌘Q waits for `stop()`, and with it for this.
                    let saved = SenderController.save(summary)
                    Task { @MainActor in await self?.ended(summary, saved: saved) }
                }
            )
            guard phase == .connecting else { return }
            phase = .running
            callbacks.status("Conectado a \(target.name). Arraste janelas para o monitor “2Displays”; a posição dele fica em Ajustes do Sistema → Monitores.")
        } catch {
            callbacks.status("Não conectou a \(target.name): \(error)")
            await teardown()
        }
    }

    /// Ends the session from the MacBook. The summary is saved when the session reports its end.
    func disconnect(reason: String = "encerrada no MacBook") async {
        guard phase == .connecting || phase == .running else { return }
        phase = .stopping
        if let session {
            await session.stop(reason: reason)
        }
        await teardown()
    }

    private func ended(_ summary: SessionSummary, saved: String?) async {
        if summary.receiver?.video != nil {
            callbacks.status("Desconectado de \(receiverName ?? "?"): \(summary.endReason ?? "?")." + (saved.map { " Resumo da sessão em \($0)." } ?? ""))
        }
        await teardown()
    }

    /// Stops the capture and removes the virtual display; safe to call more than once.
    private func teardown() async {
        let capture = self.capture
        self.capture = nil
        session = nil
        await capture?.stop()
        display?.stop()
        display = nil
        phase = .idle
    }

    private func show(_ snapshot: SessionSnapshot) {
        guard phase == .running else { return }
        var parts = ["\(snapshot.framesSent) quadros/s", "\(Self.number(snapshot.megabits)) Mbps"]
        if let p50 = snapshot.captureToDisplayedP50, let p95 = snapshot.captureToDisplayedP95 {
            parts.append("atraso até a tela p50 \(Self.number(p50, digits: 0)) ms, p95 \(Self.number(p95, digits: 0)) ms")
        }
        parts.append("descartados \(snapshot.framesDropped)")
        callbacks.stats(parts.joined(separator: " · "))
    }

    /// Saves a session that started (the receiver accepted the video) in `SessionLog.folder`.
    /// - Returns: where, for the window; nil when nothing was saved.
    nonisolated static func save(_ summary: SessionSummary) -> String? {
        guard summary.receiver?.video != nil else { return nil }
        do {
            let file = try SessionLog.save(summary)
            return "\(SessionLog.folderLabel)/\(file.lastPathComponent)"
        } catch {
            Log.logger("sender").error("Summary not saved: \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    static func number(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", locale: Locale(identifier: "pt_BR"), value)
    }
}
