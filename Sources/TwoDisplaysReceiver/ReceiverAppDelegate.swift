import AppKit
import TwoDisplaysKit
import TwoDisplaysReceiverCore

/// A black full-screen window: "waiting for the MacBook" until a sender connects, then its video,
/// pixel for pixel. One session at a time; when it ends, back to waiting.
///
/// Only the paired MacBook gets a session (#10). P on the waiting screen opens the pairing for two
/// minutes and shows the code to type on the MacBook.
@MainActor
final class ReceiverAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var root: ReceiverRootView?
    private var service: ReceiverService?
    private var renderer: MetalRenderer?
    private var awake: PowerAssertion?
    private var name = "iMac"
    private var showingVideo = false
    private let log = Log.logger("app")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = AppMenu.make(appName: "2Displays Receptor")
        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)

        var problem: String?
        do {
            renderer = try MetalRenderer()
        } catch {
            problem = "O Metal não está disponível neste Mac: \(error)."
            log.error("Metal unavailable: \(String(describing: error), privacy: .public)")
        }

        let root = ReceiverRootView(frame: frame, renderer: renderer)
        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "2Displays Receptor"
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = root
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(root)
        NSApp.activate()
        window.toggleFullScreen(nil)
        self.window = window
        self.root = root
        log.info("Receptor aberto, versão \(TwoDisplays.version, privacy: .public)")

        if let problem {
            root.showWaiting(status: problem)
            return
        }
        root.showWaiting(status: "Aguardando conexão do MacBook…")
        startService()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationWillTerminate(_ notification: Notification) {
        service?.stop()
        awake = nil
    }

    private func startService() {
        let store: PairingStore
        do {
            // Read once per launch: each Keychain read can make macOS ask for the password.
            store = CachingPairingStore(try KeychainPairingStore())
        } catch {
            root?.showWaiting(status: "Não foi possível abrir o Keychain: \(error).")
            return
        }
        let service = ReceiverService(store: store, callbacks: .init(
            started: { [weak self] offer, peer, receiver in self?.sessionStarted(offer, peer, receiver) },
            ended: { [weak self] summary in self?.sessionEnded(summary) },
            pairingWindow: { [weak self] open in self?.pairingWindow(open) },
            pairingCode: { [weak self] code, sender in self?.root?.showPairingCode(PairingCrypto.displayed(code), from: sender.name) },
            pairingEnded: { [weak self] result in self?.pairingEnded(result) },
            overlay: { [weak self] show in self?.root?.setOverlay(show) }
        ))
        self.service = service
        name = Host.current().localizedName ?? "iMac"
        root?.onPairKey = { [weak self] in self?.openPairing() }
        let name = self.name
        Task {
            do {
                _ = try await service.start(name: name)
                showDetail()
            } catch {
                root?.showWaiting(status: "Não foi possível esperar conexões: \(error).")
            }
        }
    }

    /// Where the iMac is announced, and which MacBook it takes sessions from.
    private func showDetail() {
        let paired: String
        do {
            if let peer = try service?.pairedPeer() {
                paired = "Pareado com “\(peer.name)”. Para parear outro MacBook, aperte P."
            } else {
                paired = "Nenhum MacBook pareado ainda: aperte P para parear."
            }
        } catch {
            paired = "Não foi possível ler o pareamento no Keychain: \(error)."
        }
        root?.setDetail("Visível na rede como “\(name)”.\n\(paired)")
    }

    // MARK: - Pairing (#10)

    private func openPairing() {
        guard let service, !showingVideo else { return }
        Task {
            do {
                _ = try await service.openPairing()
            } catch {
                root?.showWaiting(status: "Aguardando conexão do MacBook…", previous: "Não foi possível abrir o pareamento: \(error).")
            }
        }
    }

    private func pairingWindow(_ open: Bool) {
        guard !showingVideo else { return }
        if open {
            root?.showWaiting(status: "Pareamento aberto por 2 minutos")
            root?.setDetail("No MacBook, abra o 2Displays, escolha “\(name)” e clique Parear.")
        } else {
            root?.hidePairingCode()
            root?.showWaiting(status: "Aguardando conexão do MacBook…", previous: "O pareamento fechou.")
            showDetail()
        }
    }

    private func pairingEnded(_ result: Result<PairedPeer, PairingError>) {
        root?.hidePairingCode()
        switch result {
        case .success(let peer):
            root?.showWaiting(status: "Aguardando conexão do MacBook…", previous: "Pareado com “\(peer.name)”.")
            showDetail()
        case .failure(let error):
            let again = service?.window.canTryAgain == true ? " O pareamento continua aberto: tente de novo no MacBook." : ""
            root?.showWaiting(status: "Pareamento aberto por 2 minutos", previous: "O pareamento não deu certo: \(error).\(again)")
        }
    }

    // MARK: - Sessions

    private func sessionStarted(_ offer: VideoOffer, _ peer: Hello, _ receiver: VideoSessionReceiver) {
        guard let root, let service else { return }
        showingVideo = true
        root.hidePairingCode()
        do {
            awake = try PowerAssertion(reason: "2Displays: mostrando a tela do MacBook")
        } catch {
            log.error("Power assertion: \(String(describing: error), privacy: .public)")
        }
        let screen = window?.screen ?? NSScreen.main
        let verdict = DisplayModeCheck.verdict(
            screenPoints: PixelSize(width: Int(screen?.frame.width ?? 0), height: Int(screen?.frame.height ?? 0)),
            scale: Double(screen?.backingScaleFactor ?? 1),
            video: offer.size
        )
        root.showVideo(
            size: offer.size, frames: service.frames, lossless: offer.sessionMode == .lossless ? service.lossless : nil,
            receiver: receiver, warning: DisplayModeCheck.warning(verdict, video: offer.size)
        )
        NSCursor.setHiddenUntilMouseMoves(true)
        log.notice("Mostrando \(offer.width, privacy: .public)×\(offer.height, privacy: .public) (\(offer.sessionMode.rawValue, privacy: .public)), 1:1 \(verdict == .oneToOne, privacy: .public)")
    }

    private func sessionEnded(_ summary: VideoSessionReceiver.Summary) {
        awake = nil
        showingVideo = false
        let reason = summary.error.map { "Conexão encerrada: \($0)." } ?? "Conexão encerrada pelo MacBook."
        root?.showWaiting(status: "Aguardando conexão do MacBook…", previous: reason)
        showDetail()
    }
}

/// The video under the waiting screen, the warning banner and the overlay (#11). Esc leaves full
/// screen; S shows or hides the overlay during a session.
final class ReceiverRootView: NSView {
    /// How often the overlay's numbers are refreshed.
    static let overlayRefresh = 0.5

    private let video: VideoView?
    private let waiting = WaitingView()
    private let banner = NSTextField(wrappingLabelWithString: "")
    private var bannerTimer: Timer?
    private let overlay = StatsOverlayView()
    /// The overlay is wanted (S or the MacBook); it shows only over a session's video.
    private var overlayWanted = false
    private var overlayTimer: Timer?
    private weak var receiver: VideoSessionReceiver?
    /// The session's video, for the overlay to stay below the MacBook's menu bar in it.
    private var videoSize: PixelSize?

    init(frame: NSRect, renderer: MetalRenderer?) {
        video = renderer.map { VideoView(frame: frame, renderer: $0) }
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        for view in [video, waiting].compactMap({ $0 }) {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor),
                view.topAnchor.constraint(equalTo: topAnchor),
                view.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }

        banner.font = .systemFont(ofSize: 16, weight: .medium)
        banner.textColor = .black
        banner.backgroundColor = NSColor(red: 1, green: 0.85, blue: 0.3, alpha: 0.95)
        banner.drawsBackground = true
        banner.alignment = .center
        banner.isHidden = true
        banner.translatesAutoresizingMaskIntoConstraints = false
        addSubview(banner)
        NSLayoutConstraint.activate([
            banner.centerXAnchor.constraint(equalTo: centerXAnchor),
            banner.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            banner.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.8),
        ])

        overlay.isHidden = true
        overlay.pin(to: self)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }

    /// P on the waiting screen: opens the pairing (#10).
    var onPairKey: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let plain = event.modifierFlags.intersection([.command, .control, .option]).isEmpty
        let key = event.charactersIgnoringModifiers?.lowercased()
        if event.keyCode == 53, let window, window.styleMask.contains(.fullScreen) {  // Esc
            window.toggleFullScreen(nil)
        } else if key == "p", plain, !waiting.isHidden {
            onPairKey?()
        } else if key == "s", plain, waiting.isHidden {
            setOverlay(!overlayWanted)
        } else {
            super.keyDown(with: event)
        }
    }

    // MARK: - Overlay (#11)

    /// Shows (true) or hides the overlay: S on the iMac, or the MacBook's checkbox.
    func setOverlay(_ show: Bool) {
        overlayWanted = show
        updateOverlay()
    }

    private func updateOverlay() {
        let visible = overlayWanted && receiver != nil && waiting.isHidden
        overlay.isHidden = !visible
        guard visible else {
            overlayTimer?.invalidate()
            overlayTimer = nil
            return
        }
        refreshOverlay()
        guard overlayTimer == nil else { return }
        overlayTimer = Timer.scheduledTimer(withTimeInterval: Self.overlayRefresh, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshOverlay() }
        }
    }

    private func refreshOverlay() {
        guard let receiver else { return updateOverlay() }
        overlay.show(receiver.overlayStats())
    }

    /// Full screen, a new screen mode: the menu bar in the video changes size with the view.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        placeOverlay()
    }

    private func placeOverlay() {
        guard let videoSize else { return }
        overlay.moveBelowMenuBar(videoHeight: videoSize.height, containerHeight: bounds.height)
    }

    func showPairingCode(_ code: String, from sender: String) {
        waiting.set(code: code, sender: sender)
    }

    func hidePairingCode() {
        waiting.set(code: nil, sender: nil)
    }

    func showWaiting(status: String, previous: String? = nil) {
        video?.stop()
        video?.isHidden = true
        hideBanner()
        receiver = nil
        waiting.isHidden = false
        updateOverlay()
        waiting.set(status: status, previous: previous)
    }

    func setDetail(_ text: String) {
        waiting.set(detail: text)
    }

    /// - Parameter lossless: the lossless session's pieces (#19); nil for video.
    func showVideo(size: PixelSize, frames: LatestFrame<DecodedVideo>, lossless: LosslessInbox?, receiver: VideoSessionReceiver, warning: String?) {
        guard let video else { return }
        waiting.isHidden = true
        video.isHidden = false
        if let lossless {
            video.startLossless(size: size, inbox: lossless, receiver: receiver)
        } else {
            video.start(size: size, frames: frames, receiver: receiver)
        }
        self.receiver = receiver
        videoSize = size
        placeOverlay()
        updateOverlay()
        if let warning {
            banner.stringValue = warning
            banner.isHidden = false
            bannerTimer?.invalidate()
            bannerTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.hideBanner() }
            }
        }
    }

    private func hideBanner() {
        bannerTimer?.invalidate()
        bannerTimer = nil
        banner.isHidden = true
    }
}

/// The waiting screen: the version, the state, where it is announced and how the last session ended,
/// and the pairing code while a MacBook pairs.
final class WaitingView: NSView {
    private let status = NSTextField(labelWithString: "")
    private let code = NSTextField(labelWithString: "")
    private let codeNote = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private let previous = NSTextField(wrappingLabelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        let title = NSTextField(labelWithString: "2Displays Receptor \(TwoDisplays.version)")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.textColor = .white
        status.font = .systemFont(ofSize: 18)
        status.textColor = NSColor(white: 0.75, alpha: 1)
        for label in [detail, previous] {
            label.font = .systemFont(ofSize: 14)
            label.textColor = NSColor(white: 0.6, alpha: 1)
            label.alignment = .center
            label.isHidden = true
        }
        code.font = .monospacedDigitSystemFont(ofSize: 96, weight: .bold)
        code.textColor = .white
        code.isHidden = true
        codeNote.font = .systemFont(ofSize: 18)
        codeNote.textColor = NSColor(white: 0.85, alpha: 1)
        codeNote.alignment = .center
        codeNote.isHidden = true
        let hint = NSTextField(labelWithString: "P abre o pareamento · S mostra as estatísticas durante a conexão · Esc sai da tela cheia · ⌘Q encerra")
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = NSColor(white: 0.5, alpha: 1)

        let stack = NSStackView(views: [title, status, code, codeNote, detail, previous, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
            stack.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.7),
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    func set(status text: String, previous text2: String? = nil) {
        status.stringValue = text
        previous.stringValue = text2 ?? ""
        previous.isHidden = text2 == nil
    }

    func set(detail text: String) {
        detail.stringValue = text
        detail.isHidden = false
    }

    /// The code in large digits, and who asked for it; nil hides both.
    func set(code text: String?, sender: String?) {
        code.stringValue = text ?? ""
        code.isHidden = text == nil
        codeNote.stringValue = sender.map { "Digite este código no 2Displays do “\($0)”." } ?? ""
        codeNote.isHidden = text == nil
    }
}
