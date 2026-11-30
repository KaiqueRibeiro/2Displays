import AppKit
import TelaExtraKit

/// A small window with the state. The controls for the virtual display and the video come in #9.
@MainActor
final class SenderAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private let log = Log.logger("app")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = AppMenu.make(appName: "TelaExtra")

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 180),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "TelaExtra"
        window.isReleasedWhenClosed = false

        let title = NSTextField(labelWithString: "TelaExtra \(TelaExtra.version)")
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: "O monitor virtual e o envio da imagem para o iMac chegam na próxima versão.")
        detail.textColor = .secondaryLabelColor
        let quit = NSButton(title: "Sair", target: NSApp, action: #selector(NSApplication.terminate(_:)))
        quit.keyEquivalent = "q"
        quit.keyEquivalentModifierMask = [.command]

        let stack = NSStackView(views: [title, detail, quit])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = window
        log.info("Emissor aberto, versão \(TelaExtra.version, privacy: .public)")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
