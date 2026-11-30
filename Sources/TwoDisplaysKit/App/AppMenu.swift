#if canImport(AppKit)
import AppKit

/// The minimal menu bar of both apps (no storyboard): About, Hide and Quit.
@MainActor
public enum AppMenu {
    public static func make(appName: String) -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)

        let menu = NSMenu(title: appName)
        menu.addItem(withTitle: "Sobre o \(appName)", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Ocultar \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Encerrar \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = menu
        return main
    }
}
#endif
