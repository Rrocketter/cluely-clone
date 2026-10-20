import AppKit
import GlassCore

final class MenuBarController {
    private let statusItem: NSStatusItem
    private var testPanel: OverlayPanel?

    init() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "circle.lefthalf.filled",
            accessibilityDescription: "Glass"
        )

        let menu = NSMenu()
        let title = NSMenuItem(title: "Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        let debugItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        let debugMenu = NSMenu(title: "Debug")
        let testItem = NSMenuItem(title: "Show test panel", action: #selector(toggleTestPanel), keyEquivalent: "")
        testItem.target = self
        debugMenu.addItem(testItem)
        debugItem.submenu = debugMenu
        menu.addItem(debugItem)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(
            title: "Quit Glass",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        ))
        statusItem.menu = menu
    }

    @objc func toggleTestPanel() {
        if let panel = testPanel {
            panel.orderOut(nil)
            panel.close()
            testPanel = nil
            Log.app.info("test panel hidden")
            return
        }
        let size = NSSize(width: 520, height: 160)
        let frame = (NSScreen.main ?? NSScreen.screens[0]).visibleFrame
        let rect = NSRect(
            x: frame.midX - size.width / 2,
            y: frame.maxY - size.height - 40,
            width: size.width,
            height: size.height
        )
        let panel = OverlayPanel(contentRect: rect)
        let label = NSTextField(labelWithString: "GLASS TEST")
        label.font = .systemFont(ofSize: 56, weight: .heavy)
        label.textColor = .systemRed
        label.alignment = .center
        label.frame = NSRect(x: 0, y: (size.height - 70) / 2, width: size.width, height: 70)
        label.autoresizingMask = [.width, .minYMargin, .maxYMargin]
        panel.contentView?.addSubview(label)
        panel.isReleasedWhenClosed = false
        panel.orderFrontRegardless()
        testPanel = panel
        Log.app.info("test panel shown")
    }
}
