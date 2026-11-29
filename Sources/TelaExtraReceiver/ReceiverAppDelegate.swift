import AppKit
import TelaExtraKit

/// A black full-screen window with "waiting for the connection". The video comes in #9.
@MainActor
final class ReceiverAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let log = Log.logger("app")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = AppMenu.make(appName: "TelaExtra Receptor")
        let frame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1280, height: 720)

        let window = NSWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "TelaExtra Receptor"
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary]
        window.contentView = WaitingView(frame: frame)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(window.contentView)
        NSApp.activate()
        window.toggleFullScreen(nil)
        self.window = window
        log.info("Receptor aberto, versão \(TelaExtra.version, privacy: .public)")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

/// The waiting screen. Esc leaves full screen; Cmd+Q (menu) quits.
final class WaitingView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor

        let title = NSTextField(labelWithString: "TelaExtra Receptor \(TelaExtra.version)")
        title.font = .systemFont(ofSize: 28, weight: .semibold)
        title.textColor = .white
        let status = NSTextField(labelWithString: "Aguardando conexão do MacBook…")
        status.font = .systemFont(ofSize: 18)
        status.textColor = NSColor(white: 0.75, alpha: 1)
        let hint = NSTextField(labelWithString: "Esc sai da tela cheia · ⌘Q encerra")
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = NSColor(white: 0.5, alpha: 1)

        let stack = NSStackView(views: [title, status, hint])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool { true }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53, let window, window.styleMask.contains(.fullScreen) {  // Esc
            window.toggleFullScreen(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}
