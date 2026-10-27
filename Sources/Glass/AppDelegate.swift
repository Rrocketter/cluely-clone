import AppKit
import Carbon.HIToolbox
import ScreenCaptureKit
import GlassCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var menuBar: MenuBarController?
    private var settingsStore: SettingsStore?
    private var coordinator: AskCoordinator?
    private var overlay: OverlayController?
    private var hotkeys: HotkeyCenter?
    private var settingsWindow: SettingsWindowController?
    private let screenshots = ScreenshotService()
    private var permissions: PermissionsCoordinator?
    private var requestedScreenRecording = false
    private var captureTask: Task<Void, Never>?
    private var inFlightQuestion: String?
    /// Live listening + rolling transcript (`listen.transcript`), for what-should-I-say and auto mode.
    private(set) var listen: ListenController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            SettingsWindowController.installMainMenu()
            let store = SettingsStore()
            let keychain = Keychain()
            let coordinator = AskCoordinator(
                backend: { ClaudeAPIBackend(apiKey: { try? keychain.get(account: Keychain.apiKeyAccount) }) },
                settings: { store.load() }
            )
            let permissions = PermissionsCoordinator()
            let args = ProcessInfo.processInfo.arguments
            let listen = ListenController(permissions: permissions, debugText: args.contains("--debug-listen"))
            let overlay = OverlayController(settingsStore: store, coordinator: coordinator, listen: listen)
            overlay.onSubmitQuestion = { [weak self] text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.askAboutScreen(question: trimmed.isEmpty ? nil : trimmed)
            }
            settingsStore = store
            self.permissions = permissions
            self.listen = listen
            listen.onWillStart = { [weak overlay] in overlay?.show() }
            listen.onCard = { [weak overlay] card in overlay?.showCard(card) }
            listen.onNeedsScreenRecording = { [weak self] in self?.showScreenRecordingCard(requestFirst: true) }
            self.coordinator = coordinator
            self.overlay = overlay
            let settingsWindow = SettingsWindowController(
                store: store, keychain: keychain,
                applyHotkeys: { [weak self] in self?.applyHotkeys() ?? [:] },
                pauseHotkeys: { [weak self] in self?.hotkeys?.unregisterAll() },
                applyOverlay: { [weak overlay] in overlay?.applyOpacity() }
            )
            self.settingsWindow = settingsWindow
            overlay.onOpenSettings = { [weak settingsWindow] in settingsWindow?.show() }
            menuBar = MenuBarController(overlay: overlay, listen: listen, onOpenSettings: { [weak settingsWindow] in settingsWindow?.show() })

            Log.app.info("Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?", privacy: .public) launched")
            overlay.show()

            let bindings = store.load().hotkeys
            hotkeys = HotkeyCenter()
            let failures = applyHotkeys()
            if !failures.isEmpty {
                let lines = HotkeyAction.allCases.compactMap { action -> String? in
                    guard let status = failures[action] else { return nil }
                    let combo = bindings.map[action]?.display ?? "?"
                    let why = status == OSStatus(eventHotKeyExistsErr) ? "already used by another app" : "error \(status)"
                    return "\(action.displayName) (\(combo)): \(why)"
                }
                overlay.showCard(StatusCard(title: "Some shortcuts aren't available", message: lines.joined(separator: "\n")))
            }
            // --debug-listen: start listening at launch and log recognized text publicly.
            // --debug-listen-stop-after N: also stop after N seconds.
            if args.contains("--debug-listen") {
                listen.start()
                if let i = args.firstIndex(of: "--debug-listen-stop-after"), i + 1 < args.count, let secs = Double(args[i + 1]) {
                    Task { @MainActor [weak listen] in
                        try? await Task.sleep(for: .seconds(secs))
                        listen?.stop()
                    }
                }
            }
        }
    }

    /// (Re)registers the saved hotkeys; returns the failures.
    @MainActor
    private func applyHotkeys() -> [HotkeyAction: OSStatus] {
        guard let center = hotkeys, let settingsStore else { return [:] }
        return center.register(settingsStore.load().hotkeys) { [weak self] action in
            guard let self, let overlay = self.overlay else { return }
            switch action {
            case .toggle: overlay.toggle()
            case .moveLeft: overlay.nudge(dx: -1, dy: 0)
            case .moveRight: overlay.nudge(dx: 1, dy: 0)
            case .moveUp: overlay.nudge(dx: 0, dy: 1)
            case .moveDown: overlay.nudge(dx: 0, dy: -1)
            case .screenshot:
                // Only take the field's text when the user is typing in the overlay; never take focus.
                let question = overlay.isKey ? overlay.pendingQuestion() : nil
                overlay.show()
                self.askAboutScreen(question: question)
            case .say:
                Log.app.info("say hotkey (not built yet)")
                overlay.showCard(StatusCard(title: "Say", message: "What should I say isn't built yet."))
            }
        }
    }

    /// Shared by the screenshot hotkey and the field's Return: key check, permission check,
    /// capture, then ask. Every failure shows a card (without taking focus) and leaves the typed
    /// question in the field. A newer press cancels an in-flight capture and inherits its
    /// question when it has none of its own.
    @MainActor
    private func askAboutScreen(question: String?) {
        guard let overlay, let coordinator, let permissions else { return }
        let question = question ?? (captureTask != nil ? inFlightQuestion : nil)
        captureTask?.cancel()
        captureTask = nil
        inFlightQuestion = nil
        overlay.setCapturing(false)
        let key = (try? Keychain().get(account: Keychain.apiKeyAccount)) ?? nil
        guard let key, !key.isEmpty else {
            overlay.showCard(StatusCard(title: "API key needed", message: "Add your Anthropic API key in Settings › API key.",
                actionTitle: "Open Settings", action: { [weak self] in self?.settingsWindow?.show() }))
            return
        }
        guard permissions.screenRecordingGranted() else {
            showScreenRecordingCard(requestFirst: true)
            return
        }
        let center = overlay.panelCenter
        overlay.setCapturing(true)
        inFlightQuestion = question
        captureTask = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    overlay.setCapturing(false)
                    captureTask = nil
                    inFlightQuestion = nil
                }
            }
            do {
                let jpeg = try await screenshots.captureJPEG(displayContaining: center)
                guard !Task.isCancelled else { return }
                if ProcessInfo.processInfo.arguments.contains("--debug-save-shot") {
                    try? jpeg.write(to: URL(fileURLWithPath: "/tmp/glass-shot.jpg"))
                }
                guard let content = PromptBuilder.userContent(kind: .screen(question: question), screenshot: jpeg, transcript: "") else {
                    Log.app.error("no content to ask")
                    overlay.showCard(StatusCard(title: "Nothing to ask", message: "Glass couldn't build a request from the screenshot."))
                    return
                }
                overlay.consumeQuestion(question)
                coordinator.ask(content, solveCode: true)
            } catch {
                guard !Task.isCancelled else { return }
                let ns = error as NSError
                if ns.domain == SCStreamErrorDomain, ns.code == SCStreamError.Code.userDeclined.rawValue {
                    Log.app.error("screen capture denied by TCC")
                    showScreenRecordingCard(requestFirst: false)
                    return
                }
                Log.app.error("screenshot failed: \(error.localizedDescription, privacy: .public)")
                overlay.showCard(StatusCard(title: "Screenshot failed", message: error.localizedDescription))
            }
        }
    }

    @MainActor
    private func showScreenRecordingCard(requestFirst: Bool) {
        guard let overlay, let permissions else { return }
        if requestFirst, !requestedScreenRecording {
            requestedScreenRecording = true
            permissions.requestScreenRecording()
        }
        overlay.showCard(StatusCard(
            title: "Screen Recording needed",
            message: "Glass needs Screen Recording to see your screen and hear call audio. After enabling it, quit and reopen Glass.",
            actionTitle: "Open System Settings",
            action: { [permissions] in permissions.openSystemSettings(.screenRecording) }
        ))
    }
}
