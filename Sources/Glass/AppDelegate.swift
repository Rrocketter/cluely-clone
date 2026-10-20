import AppKit
import GlassCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var settingsStore: SettingsStore?
    private var coordinator: AskCoordinator?
    private var overlay: OverlayController?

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
            menuBar = MenuBarController(overlay: overlay, coordinator: coordinator)

            Log.app.info("Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?", privacy: .public) launched")
            overlay.show()
            if ProcessInfo.processInfo.arguments.contains("--debug-audio-probe") {
                menuBar?.runAudioProbe()
            }
        }
    }
}
