import AppKit
import Carbon.HIToolbox
import GlassCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var settingsStore: SettingsStore?
    private var coordinator: AskCoordinator?
    private var overlay: OverlayController?
    private var hotkeys: HotkeyCenter?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let store = SettingsStore()
            let keychain = Keychain()
            let coordinator = AskCoordinator(
                backend: { ClaudeAPIBackend(apiKey: { try? keychain.get(account: Keychain.apiKeyAccount) }) },
                settings: { store.load() }
            )
            let overlay = OverlayController(settingsStore: store, coordinator: coordinator)
            overlay.onSubmitQuestion = { [weak overlay, weak coordinator] text in
                guard let content = PromptBuilder.userContent(kind: .screen(question: text), screenshot: nil, transcript: "") else {
                    overlay?.showCard(StatusCard(title: "Nothing to ask", message: "Type a question, then press Return."))
                    return
                }
                coordinator?.ask(content)
            }
            settingsStore = store
            self.coordinator = coordinator
            self.overlay = overlay
            menuBar = MenuBarController(overlay: overlay)

            Log.app.info("Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?", privacy: .public) launched")
            overlay.show()

            let bindings = store.load().hotkeys
            let center = HotkeyCenter()
            hotkeys = center
            let failures = center.register(bindings) { [weak overlay] action in
                guard let overlay else { return }
                switch action {
                case .toggle: overlay.toggle()
                case .moveLeft: overlay.nudge(dx: -1, dy: 0)
                case .moveRight: overlay.nudge(dx: 1, dy: 0)
                case .moveUp: overlay.nudge(dx: 0, dy: 1)
                case .moveDown: overlay.nudge(dx: 0, dy: -1)
                case .screenshot:
                    Log.app.info("screenshot hotkey (not built yet)")
                    overlay.showCard(StatusCard(title: "Screenshot", message: "Screenshot ask arrives in the next update."), focus: true)
                case .say:
                    Log.app.info("say hotkey (not built yet)")
                    overlay.showCard(StatusCard(title: "Say", message: "Live listening isn't built yet."), focus: true)
                }
            }
            if !failures.isEmpty {
                let lines = HotkeyAction.allCases.compactMap { action -> String? in
                    guard let status = failures[action] else { return nil }
                    let combo = bindings.map[action]?.display ?? "?"
                    let why = status == OSStatus(eventHotKeyExistsErr) ? "already used by another app" : "error \(status)"
                    return "\(action.displayName) (\(combo)): \(why)"
                }
                overlay.showCard(StatusCard(title: "Some shortcuts aren't available", message: lines.joined(separator: "\n")))
            }
            if ProcessInfo.processInfo.arguments.contains("--debug-audio-probe") {
                menuBar?.runAudioProbe()
            }
        }
    }
}
