import AppKit
import GlassCore

@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    private let statusItem: NSStatusItem
    private let overlay: OverlayController
    private let listen: ListenController
    private let menu = NSMenu()
    private let listenItem: NSMenuItem

    private let onOpenGlassSettings: () -> Void

    init(overlay: OverlayController, listen: ListenController, onOpenSettings: @escaping () -> Void) {
        self.overlay = overlay
        self.listen = listen
        self.onOpenGlassSettings = onOpenSettings
        listenItem = NSMenuItem(title: "Start Listening", action: #selector(toggleListen), keyEquivalent: "")
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "circle.lefthalf.filled",
            accessibilityDescription: "Glass"
        )

        let title = NSMenuItem(title: "Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")", action: nil, keyEquivalent: "")
        title.isEnabled = false
        super.init()
        menu.addItem(title)
        menu.addItem(.separator())
        let toggleItem = NSMenuItem(title: "Show/Hide Glass", action: #selector(toggleOverlay), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        let sessionItem = NSMenuItem(title: "New session", action: #selector(newSession), keyEquivalent: "")
        sessionItem.target = self
        menu.addItem(sessionItem)
        listenItem.target = self
        menu.addItem(listenItem)
        menu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(openGlassSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Quit Glass",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        menu.delegate = self
        statusItem.menu = menu
    }

    nonisolated func menuNeedsUpdate(_ menu: NSMenu) {
        MainActor.assumeIsolated {
            listenItem.title = listen.isActive ? "Stop Listening" : "Start Listening"
        }
    }

    @objc private func toggleListen() {
        listen.toggle()
    }

    @objc private func toggleOverlay() {
        overlay.toggleVisibility()
    }

    @objc private func openGlassSettings() {
        onOpenGlassSettings()
    }

    @objc private func newSession() {
        overlay.newSession()
    }
}
