import AppKit
import CoreGraphics
import TwoDisplaysKit
import TwoDisplaysSenderCore

/// What the sender app does: lists the receivers on Bonjour and, when the owner picks one by name
/// and connects, creates the virtual display, captures it and streams it. Disconnecting (or the
/// session ending) stops the capture, removes the virtual display and saves the session summary.
///
/// Sessions go only to the paired iMac, over TLS with the pairing key (#10). Pairing: the owner
/// opens it on the iMac (P), clicks Parear here and types the code the iMac shows.
@MainActor
final class SenderController {
    enum Phase {
        case idle
        /// Waiting for the owner to type the code shown on the iMac.
        case pairing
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
    private var store: PairingStore?
    private var identity: PairingIdentity?
    private var initiator: PairingInitiator?
    /// The iMac just paired with: its pairing listener takes a few seconds to leave Bonjour, and
    /// meanwhile the button must say Conectar.
    private var justPaired: String?
    /// The iMac being paired with, to connect to it right after.
    private var pairingName: String?
    private let log = Log.logger("sender")

    /// The "Estatísticas no iMac" checkbox (#11), kept between launches.
    static let overlayDefaultsKey = "overlayOnIMac"
    private(set) var overlayOnIMac = UserDefaults.standard.bool(forKey: SenderController.overlayDefaultsKey)

    /// "Só vídeo" or "Sem perdas" (#19), kept between launches; used at the next connection.
    static let modeDefaultsKey = "sessionMode"
    var mode: SessionMode = SessionMode(rawValue: UserDefaults.standard.string(forKey: SenderController.modeDefaultsKey) ?? "") ?? .video {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Self.modeDefaultsKey) }
    }

    init(callbacks: Callbacks) {
        self.callbacks = callbacks
        do {
            // Read once per launch: each Keychain read can make macOS ask for the password.
            let store = CachingPairingStore(try KeychainPairingStore())
            identity = PairingIdentity(id: try store.deviceID(), name: Host.current().localizedName ?? "MacBook")
            self.store = store
        } catch {
            callbacks.status("Não foi possível abrir o Keychain: \(error).")
        }
    }

    func startWatching() {
        do {
            let watcher = try ServiceWatcher(roles: [TransportPolicy.receiverRole, TransportPolicy.pairingRole])
            watcher.start { [weak self] found in
                Task { @MainActor in self?.update(found) }
            }
            self.watcher = watcher
        } catch {
            callbacks.status("Não foi possível procurar receptores: \(error).")
        }
    }

    private var receivers: [ServiceBrowser.Found] {
        found.filter { $0.role == TransportPolicy.receiverRole }
    }

    private func update(_ found: [ServiceBrowser.Found]) {
        self.found = found
        if let id = justPaired, !found.contains(where: { $0.role == TransportPolicy.pairingRole && $0.deviceID == id }) {
            justPaired = nil
        }
        callbacks.receivers(receivers.map(\.name))
    }

    private func target(_ name: String?) -> ServiceBrowser.Found? {
        guard let target = ReceiverSelection.target(among: receivers, name: \.name, chosen: name) else {
            callbacks.status(name == nil ? "Escolha um receptor da lista." : "O receptor “\(name!)” não está mais na rede (ou há dois com esse nome).")
            return nil
        }
        return target
    }

    /// The key for `target`, when this MacBook is paired with it.
    private func pairedKey(for target: ServiceBrowser.Found) -> PairedPeer? {
        guard let id = target.deviceID, let peer = try? store?.pairedPeer(), peer.id == id else { return nil }
        return peer
    }

    /// What the main button does when nothing is going on. With the pairing open on that iMac (P),
    /// it pairs even with a pairing already kept: to pair again, after the iMac paired with another
    /// MacBook, for example.
    func shouldPair(with name: String?) -> Bool {
        guard let target = ReceiverSelection.target(among: receivers, name: \.name, chosen: name) else { return false }
        let pairingOpen = found.contains { $0.role == TransportPolicy.pairingRole && $0.deviceID == target.deviceID }
        let pairedID = (try? store?.pairedPeer())?.id
        return ReceiverSelection.action(receiverID: target.deviceID, pairedID: pairedID, pairingOpen: pairingOpen, justPaired: justPaired) == .pair
    }

    // MARK: - Pairing (#10)

    /// Begins pairing with the receiver named `name`: the key exchange, up to the code on its screen.
    func pair(with name: String?) async {
        guard phase == .idle, let store, let identity else { return }
        guard let target = target(name) else { return }
        guard let id = target.deviceID,
              let listener = found.first(where: { $0.role == TransportPolicy.pairingRole && $0.deviceID == id })
        else {
            callbacks.status("No iMac, aperte P na tela do 2Displays Receptor para abrir o pareamento. Depois clique Parear de novo.")
            return
        }
        phase = .pairing
        pairingName = target.name
        callbacks.status("Pareando com “\(target.name)”…")
        do {
            let initiator = PairingInitiator(connection: try MessageConnection.connect(to: listener.endpoint), identity: identity, store: store)
            self.initiator = initiator
            let challenge = try await initiator.start()
            guard challenge.receiver.id == id else {
                initiator.cancel()
                throw PairingError.unexpected("quem respondeu não é o “\(target.name)”")
            }
            callbacks.status("Digite o código que apareceu na tela do “\(target.name)”: o pareamento conclui sozinho no sexto dígito.")
        } catch {
            initiator = nil
            phase = .idle
            callbacks.status("O pareamento não começou: \(error).")
        }
    }

    /// The code the owner typed. Right: paired, and the session starts by itself (the extended
    /// display appears). Wrong: the pairing is cancelled, and a new try shows a new code.
    func confirmPairing(code: String) async {
        guard phase == .pairing, let initiator else { return }
        var paired = false
        do {
            let peer = try await initiator.confirm(code: code)
            justPaired = peer.id
            paired = true
            callbacks.status("Pareado com “\(peer.name)”. Conectando…")
        } catch PairingError.codeMismatch {
            callbacks.status("O código não confere com o do iMac, e o pareamento foi cancelado. Clique Parear para tentar de novo: o iMac mostra um código novo.")
        } catch {
            callbacks.status("O pareamento não deu certo: \(error).")
        }
        self.initiator = nil
        phase = .idle
        if paired {
            // The iMac's video listener is already up with the new key; a few tries in case
            // Bonjour still points to the old one for a moment.
            await connect(to: pairingName, attempts: 4)
        }
    }

    func cancelPairing() {
        guard phase == .pairing else { return }
        initiator?.cancel()
        initiator = nil
        phase = .idle
        callbacks.status("Pareamento cancelado.")
    }

    // MARK: - Sessions

    /// Connects to the receiver named `name`, the one the owner picked. Never to another, and
    /// only to the paired one.
    /// - Parameter attempts: more than one right after a pairing (passing failures are tried again).
    func connect(to name: String?, attempts: Int = 1) async {
        guard phase == .idle, let identity else { return }
        guard let target = target(name) else { return }
        guard let peer = pairedKey(for: target) else {
            callbacks.status("Este MacBook ainda não está pareado com “\(target.name)”: clique Parear.")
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
        let mode = self.mode
        let capture = ScreenCaptureSource(displayID: displayID, settings: CaptureSettings(for: encoder, mode: mode))
        capture.onStop = { [weak self] reason in
            Task { @MainActor in await self?.disconnect(reason: "a captura parou (\(reason))") }
        }
        self.capture = capture
        // With a cable plugged, the session goes through it; the Wi-Fi only if the iMac does not
        // answer through it (#25). The iMac is looked for on Bonjour through the cable itself: a
        // service found through the Wi-Fi resolves to addresses only the Wi-Fi reaches.
        let cables = CablePresence.active()
        var throughCable: ServiceBrowser.Found?
        if !cables.isEmpty, let id = target.deviceID {
            callbacks.status("Procurando \(target.name) pelo cabo (\(cables.joined(separator: ", ")))…")
            throughCable = try? await ServiceBrowser.find(role: TransportPolicy.receiverRole, deviceID: id, timeout: RoutePlan.cableSearchTimeout, route: .cable)
        }
        let cableInterface = throughCable?.cableInterface
        let routes = RoutePlan.routes(foundThroughCable: cableInterface != nil)
        // The cable is plugged but the iMac is not on it, or did not answer through it.
        var cableWarning = !cables.isEmpty && cableInterface == nil
            ? " O cabo está ligado (\(cables.joined(separator: ", "))), mas o iMac não apareceu por ele: confira o cabo e a rede do iMac."
            : ""
        do {
            let security = TransportSecurity.preSharedKey(PreSharedKey(identity: identity.id, key: peer.key))
            for (index, route) in routes.enumerated() {
                do {
                    try await ConnectRetry.run(attempts: route == .cable ? 1 : attempts, delay: .seconds(1)) { number in
                        if number > 1 { callbacks.status("Conectando a \(target.name)… (tentativa \(number))") }
                        let connection = route == .cable
                            ? try MessageConnection.connect(to: throughCable!.endpoint, security: security, route: .cable, interface: cableInterface)
                            : try MessageConnection.connect(to: target.endpoint, security: security)
                        var configuration = VideoSessionSender.Configuration(encoder: encoder, mode: mode)
                        if route == .cable { configuration.connectTimeout = RoutePlan.cableTimeout }
                        let session = try VideoSessionSender(configuration: configuration, connection: connection, hello: .app(.sender))
                        self.session = session
                        let sessionID = ObjectIdentifier(session)
                        try await session.start(
                            source: capture,
                            onSnapshot: { [weak self] snapshot in Task { @MainActor in self?.show(snapshot) } },
                            onEnd: { [weak self] summary in
                                // Written right here, while the session ends: ⌘Q waits for `stop()`, and with it for this.
                                let saved = SenderController.save(summary)
                                Task { @MainActor in await self?.ended(summary, saved: saved, session: sessionID) }
                            }
                        )
                    }
                    break
                } catch {
                    // Through the cable it did not answer: the Wi-Fi next. A refusal is an answer.
                    let last = index == routes.count - 1
                    guard route == .cable, !last, RoutePlan.fallsBack(after: error), phase == .connecting else { throw error }
                    cableWarning = " O cabo está ligado, mas o iMac não respondeu por ele: confira o cabo e a rede do iMac."
                    log.notice("No answer through the cable (\(String(describing: error), privacy: .public)); trying any route")
                    callbacks.status("O iMac não respondeu pelo cabo; conectando pelo Wi-Fi…")
                }
            }
            guard phase == .connecting else { return }
            phase = .running
            // Only when checked: unchecked leaves the iMac's own choice (S) alone.
            if overlayOnIMac { session?.setOverlay(true) }
            let via = session?.interface.map { " pelo \($0)" } ?? ""
            log.notice("Connected through \(self.session?.interface ?? "?", privacy: .public); cables \(cables.joined(separator: ","), privacy: .public), found through cable \(cableInterface?.name ?? "-", privacy: .public)")
            callbacks.status("Conectado a \(target.name)\(via).\(cableWarning) Arraste janelas para o monitor “2Displays”; a posição dele fica em Ajustes do Sistema → Monitores.")
        } catch {
            callbacks.status("Não conectou a \(target.name): \(error). Se o iMac foi pareado com outro MacBook, pareie de novo.")
            await teardown()
        }
    }

    /// The checkbox: shows or hides the overlay on the iMac now, if connected, and in the sessions
    /// after this one.
    func setOverlay(_ show: Bool) {
        overlayOnIMac = show
        UserDefaults.standard.set(show, forKey: Self.overlayDefaultsKey)
        if phase == .running { session?.setOverlay(show) }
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

    private func ended(_ summary: SessionSummary, saved: String?, session sessionID: ObjectIdentifier) async {
        // A start that failed is handled where it was started (it may be tried again), and the end
        // of an older attempt must not take down the session that came after it.
        guard phase != .connecting else { return }
        if let current = session, ObjectIdentifier(current) != sessionID { return }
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
