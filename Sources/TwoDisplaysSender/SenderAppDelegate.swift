import AppKit
import TwoDisplaysKit

/// A small window: the receivers found on the network, Pair/Connect/Disconnect, the pairing code,
/// the state and the numbers of each second.
@MainActor
final class SenderAppDelegate: NSObject, NSApplicationDelegate {
    private var window: NSWindow?
    private var controller: SenderController?
    private let receivers = NSPopUpButton()
    private let connectButton = NSButton(title: "Conectar", target: nil, action: nil)
    private let codeField = NSTextField(string: "")
    private let confirmButton = NSButton(title: "Confirmar", target: nil, action: nil)
    private var codeRow: NSStackView?
    private let status = NSTextField(wrappingLabelWithString: "")
    private let stats = NSTextField(labelWithString: "")
    private var names: [String] = []
    private var chosen: String?
    private let log = Log.logger("app")

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = AppMenu.make(appName: "2Displays")

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 260),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        window.title = "2Displays"
        window.isReleasedWhenClosed = false

        let title = NSTextField(labelWithString: "2Displays \(TwoDisplays.version)")
        title.font = .systemFont(ofSize: 20, weight: .semibold)

        let label = NSTextField(labelWithString: "Receptor:")
        receivers.target = self
        receivers.action = #selector(chose(_:))
        receivers.widthAnchor.constraint(greaterThanOrEqualToConstant: 260).isActive = true
        connectButton.target = self
        connectButton.action = #selector(toggle(_:))
        connectButton.bezelStyle = .push
        let row = NSStackView(views: [label, receivers, connectButton])
        row.orientation = .horizontal
        row.spacing = 8

        // The pairing code, shown only while pairing (#10).
        let codeLabel = NSTextField(labelWithString: "Código do iMac:")
        codeField.placeholderString = "000 000"
        codeField.font = .monospacedDigitSystemFont(ofSize: 16, weight: .medium)
        codeField.widthAnchor.constraint(equalToConstant: 110).isActive = true
        codeField.target = self
        codeField.action = #selector(confirmCode(_:))
        confirmButton.target = self
        confirmButton.action = #selector(confirmCode(_:))
        confirmButton.bezelStyle = .push
        let codeRow = NSStackView(views: [codeLabel, codeField, confirmButton])
        codeRow.orientation = .horizontal
        codeRow.spacing = 8
        codeRow.isHidden = true
        self.codeRow = codeRow

        status.textColor = .secondaryLabelColor
        status.preferredMaxLayoutWidth = 520
        stats.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        stats.textColor = .secondaryLabelColor
        let note = NSTextField(wrappingLabelWithString: "Enquanto conectado, o monitor virtual “2Displays” aparece em Ajustes do Sistema → Monitores, e o indicador roxo de gravação de tela fica na barra de menus.")
        note.font = .systemFont(ofSize: 11)
        note.textColor = .tertiaryLabelColor
        note.preferredMaxLayoutWidth = 520
        let quit = NSButton(title: "Sair", target: NSApp, action: #selector(NSApplication.terminate(_:)))

        let stack = NSStackView(views: [title, row, codeRow, status, stats, note, quit])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 20, bottom: 20, right: 20)
        window.contentView = stack
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        self.window = window

        let controller = SenderController(callbacks: .init(
            receivers: { [weak self] names in self?.showReceivers(names) },
            phase: { [weak self] phase in self?.show(phase) },
            status: { [weak self] text in self?.status.stringValue = text },
            stats: { [weak self] text in self?.stats.stringValue = text }
        ))
        self.controller = controller
        showReceivers([])
        status.stringValue = "Escolha o iMac na lista. Na primeira vez, clique Parear; depois, Conectar."
        controller.startWatching()
        log.info("Emissor aberto, versão \(TwoDisplays.version, privacy: .public)")
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    /// With a session on, ends it first: the capture stops, the virtual display goes away and the
    /// summary is saved.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let controller, controller.phase != .idle else { return .terminateNow }
        if controller.phase == .pairing {
            controller.cancelPairing()
            return .terminateNow
        }
        Task {
            await controller.disconnect(reason: "o 2Displays foi encerrado")
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    @objc private func chose(_ sender: NSPopUpButton) {
        chosen = names.isEmpty ? nil : sender.titleOfSelectedItem
        if let controller { show(controller.phase) }
    }

    @objc private func toggle(_ sender: NSButton) {
        guard let controller else { return }
        Task {
            switch controller.phase {
            case .idle:
                if controller.isPaired(with: chosen) {
                    await controller.connect(to: chosen)
                } else {
                    await controller.pair(with: chosen)
                }
            case .pairing:
                controller.cancelPairing()
            case .connecting, .running, .stopping:
                await controller.disconnect()
            }
        }
    }

    @objc private func confirmCode(_ sender: Any) {
        guard let controller, controller.phase == .pairing else { return }
        let code = codeField.stringValue
        codeField.stringValue = ""
        Task { await controller.confirmPairing(code: code) }
    }

    private func showReceivers(_ list: [String]) {
        names = list
        receivers.removeAllItems()
        if list.isEmpty {
            receivers.addItem(withTitle: "Procurando receptores na rede…")
            receivers.isEnabled = false
            chosen = nil
            return
        }
        receivers.isEnabled = controller?.phase == .idle
        receivers.addItems(withTitles: list)
        if let chosen, list.contains(chosen) {
            receivers.selectItem(withTitle: chosen)
        } else {
            // Shown selected, but nothing connects until the owner clicks Connect.
            chosen = receivers.titleOfSelectedItem
        }
        if let controller { show(controller.phase) }
    }

    private func show(_ phase: SenderController.Phase) {
        codeRow?.isHidden = phase != .pairing
        if phase == .pairing { window?.makeFirstResponder(codeField) }
        switch phase {
        case .idle:
            connectButton.title = controller?.isPaired(with: chosen) == false && !names.isEmpty ? "Parear" : "Conectar"
            connectButton.isEnabled = true
            receivers.isEnabled = !names.isEmpty
        case .pairing:
            connectButton.title = "Cancelar"
            connectButton.isEnabled = true
            receivers.isEnabled = false
        case .connecting:
            connectButton.title = "Desconectar"
            connectButton.isEnabled = true
            receivers.isEnabled = false
        case .running:
            connectButton.title = "Desconectar"
            connectButton.isEnabled = true
            receivers.isEnabled = false
        case .stopping:
            connectButton.isEnabled = false
            receivers.isEnabled = false
        }
    }
}
