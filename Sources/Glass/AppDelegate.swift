import AppKit
import Carbon.HIToolbox
import GlassCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var settingsStore: SettingsStore?
    private var coordinator: AskCoordinator?
    private var overlay: OverlayController?
    private var hotkeys: HotkeyCenter?
    private let screenshots = ScreenshotService()
    private var permissions: PermissionsCoordinator?
    private var requestedScreenRecording = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            let store = SettingsStore()
            let keychain = Keychain()
            let coordinator = AskCoordinator(
                backend: { ClaudeAPIBackend(apiKey: { try? keychain.get(account: Keychain.apiKeyAccount) }) },
                settings: { store.load() }
            )
            let overlay = OverlayController(settingsStore: store, coordinator: coordinator)
            overlay.onSubmitQuestion = { [weak self] text in
                self?.askAboutScreen(question: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text)
            }
            settingsStore = store
            permissions = PermissionsCoordinator()
            self.coordinator = coordinator
            self.overlay = overlay
            menuBar = MenuBarController(overlay: overlay)

            Log.app.info("Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?", privacy: .public) launched")
            overlay.show()

            let bindings = store.load().hotkeys
            let center = HotkeyCenter()
            hotkeys = center
            let failures = center.register(bindings) { [weak self, weak overlay] action in
                guard let overlay else { return }
                switch action {
                case .toggle: overlay.toggle()
                case .moveLeft: overlay.nudge(dx: -1, dy: 0)
                case .moveRight: overlay.nudge(dx: 1, dy: 0)
                case .moveUp: overlay.nudge(dx: 0, dy: 1)
                case .moveDown: overlay.nudge(dx: 0, dy: -1)
                case .screenshot:
                    overlay.show(focus: true)
                    self?.askAboutScreen(question: overlay.takeQuestion())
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

    /// Shared by the screenshot hotkey and the field's Return: key check, permission check,
    /// capture, then ask. Every failure shows a card.
    @MainActor
    private func askAboutScreen(question: String?) {
        guard let overlay, let coordinator, let permissions else { return }
        let key = (try? Keychain().get(account: Keychain.apiKeyAccount)) ?? nil
        guard let key, !key.isEmpty else {
            overlay.showCard(StatusCard(title: "API key needed", message: "Add your Anthropic API key in Settings › API key."), focus: true)
            return
        }
        guard permissions.screenRecordingGranted() else {
            if !requestedScreenRecording {
                requestedScreenRecording = true
                permissions.requestScreenRecording()
            }
            overlay.showCard(StatusCard(
                title: "Screen Recording needed",
                message: "Glass needs Screen Recording to see your screen. After enabling it, quit and reopen Glass.",
                actionTitle: "Open System Settings",
                action: { [permissions] in permissions.openSystemSettings(.screenRecording) }
            ), focus: true)
            return
        }
        let center = overlay.panelCenter
        Task { @MainActor in
            do {
                let jpeg = try await screenshots.captureJPEG(displayContaining: center)
                if ProcessInfo.processInfo.arguments.contains("--debug-save-shot") {
                    try? jpeg.write(to: URL(fileURLWithPath: "/tmp/glass-shot.jpg"))
                }
                guard let content = PromptBuilder.userContent(kind: .screen(question: question), screenshot: jpeg, transcript: "") else { return }
                coordinator.ask(content)
            } catch {
                Log.app.error("screenshot failed: \(error.localizedDescription, privacy: .public)")
                overlay.showCard(StatusCard(title: "Screenshot failed", message: error.localizedDescription), focus: true)
            }
        }
    }
}
