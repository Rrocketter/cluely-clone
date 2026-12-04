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
    private var autoMode: AutoModeController?
    private var autoTimer: Timer?
    /// Cached `Settings.autoMode` (refreshed in `syncAutoMode()`), so segments don't decode settings.
    private var autoModeOn = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            SettingsWindowController.installMainMenu()
            let store = SettingsStore()
            let keychain = Keychain()
            APIKeyCache.shared.warm()
            let coordinator = AskCoordinator(
                backend: { ClaudeAPIBackend(apiKey: { APIKeyCache.shared.get() }) },
                settings: { store.load() }
            )
            let permissions = PermissionsCoordinator()
            let args = ProcessInfo.processInfo.arguments
            let listen = ListenController(permissions: permissions, debugText: args.contains("--debug-listen"))
            let overlay = OverlayController(settingsStore: store, coordinator: coordinator, listen: listen)
            overlay.onSay = { [weak self] in self?.askWhatToSay() }
            overlay.onSubmitQuestion = { [weak self] text in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                self?.askAboutScreen(question: trimmed.isEmpty ? nil : trimmed)
            }
            settingsStore = store
            self.permissions = permissions
            self.listen = listen
            let autoMode = AutoModeController(silence: 0.6)
            self.autoMode = autoMode
            autoMode.onTrigger = { [weak self] question in
                Log.app.info("auto: question detected (\(question.count, privacy: .public) chars)")
                self?.askWhatToSay(auto: true)
            }
            autoMode.onSuppressedByMe = { Log.app.info("auto: suppressed by me speech") }
            autoMode.onLikelyEcho = { [weak overlay] in
                // Not shown over a hidden overlay (auto never reveals it); it's there when shown.
                overlay?.showCard(StatusCard(title: "Auto mode is hearing you talk over them",
                    message: "Use headphones — your mic is picking up the call audio."), reveal: false)
            }
            autoModeOn = store.load().autoMode
            listen.onSegmentApplied = { [weak self, weak listen, weak autoMode] _ in
                guard let self, let listen, self.autoModeOn else { return }
                autoMode?.observe(listen.transcript)
            }
            listen.onPhaseChanged = { [weak self] in self?.syncAutoMode() }
            overlay.onAutoModeChanged = { [weak self] in self?.syncAutoMode() }
            listen.onWillStart = { [weak overlay] in overlay?.show() }
            listen.onCard = { [weak overlay] card in overlay?.showCard(card) }
            listen.onNeedsScreenRecording = { [weak self] in self?.showScreenRecordingCard(requestFirst: true) }
            self.coordinator = coordinator
            self.overlay = overlay
            let settingsWindow = SettingsWindowController(
                store: store, keychain: keychain,
                applyHotkeys: { [weak self] in self?.applyHotkeys() ?? [:] },
                pauseHotkeys: { [weak self] in self?.hotkeys?.unregisterAll() },
                applyOverlay: { [weak self, weak overlay] in
                    overlay?.applyOpacity()
                    overlay?.syncAutoMode()
                    self?.syncAutoMode()
                }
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
                // --debug-say-after N: fire the say flow once after N seconds.
                if let i = args.firstIndex(of: "--debug-say-after"), i + 1 < args.count, let secs = Double(args[i + 1]) {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(for: .seconds(secs))
                        self?.overlay?.show()
                        self?.askWhatToSay()
                    }
                }
                if let i = args.firstIndex(of: "--debug-listen-stop-after"), i + 1 < args.count, let secs = Double(args[i + 1]) {
                    Task { @MainActor [weak listen] in
                        try? await Task.sleep(for: .seconds(secs))
                        listen?.stop()
                    }
                }
            }
        }
    }

    /// Ticks the auto-mode controller only while listening with auto mode on.
    @MainActor
    private func syncAutoMode() {
        autoModeOn = settingsStore?.load().autoMode == true
        let on = autoModeOn && listen?.isActive == true
        if on, autoTimer == nil {
            Log.app.info("auto mode on")
            let timer = Timer(timeInterval: 0.25, target: self, selector: #selector(autoTick), userInfo: nil, repeats: true)
            RunLoop.main.add(timer, forMode: .common) // keeps ticking during menu tracking
            autoTimer = timer
        } else if !on, autoTimer != nil {
            Log.app.info("auto mode off")
            autoTimer?.invalidate()
            autoTimer = nil
            autoMode?.reset()
        }
    }

    @MainActor @objc private func autoTick() { autoMode?.tick() }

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
                overlay.show()
                self.askWhatToSay()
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
        let key = APIKeyCache.shared.get()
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
                // In a live call speed matters more: one streamed solver call instead of two candidates.
                coordinator.ask(content, solveCode: true, twoCandidates: !(self.listen?.isActive ?? false))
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

    /// "What should I say": the last few minutes of transcript (plus an optional screenshot) go to
    /// the model. Never takes focus; a failed screenshot doesn't block the answer.
    @MainActor
    private func askWhatToSay(auto: Bool = false) {
        guard let overlay, let coordinator, let permissions, let listen, let settingsStore else { return }
        if auto {
            // Never interrupt an answer or capture the user asked for.
            if case .streaming(_, auto: false) = coordinator.state {
                Log.app.info("auto: skipped, a requested answer is streaming")
                return
            }
            if coordinator.manualAnswerIsFresh() {
                Log.app.info("auto: skipped, a requested answer finished less than 20 s ago")
                return
            }
            if captureTask != nil {
                Log.app.info("auto: skipped, a capture is in flight")
                return
            }
        }
        captureTask?.cancel()
        captureTask = nil
        inFlightQuestion = nil
        overlay.setCapturing(false)
        let key = APIKeyCache.shared.get()
        guard let key, !key.isEmpty else {
            if auto { Log.app.error("auto: no API key"); return }
            overlay.showCard(StatusCard(title: "API key needed", message: "Add your Anthropic API key in Settings › API key.",
                actionTitle: "Open Settings", action: { [weak self] in self?.settingsWindow?.show() }))
            return
        }
        let settings = settingsStore.load()
        let transcript = listen.transcript.window(lastMinutes: settings.transcriptMinutes, now: .now, includeVolatile: true)
        let withScreenshot = settings.includeScreenshotInSay && permissions.screenRecordingGranted()
        guard withScreenshot || !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            if auto { Log.app.info("auto: nothing heard"); return }
            showNothingHeard()
            return
        }
        let center = overlay.panelCenter
        func send(_ jpeg: Data?) {
            guard let content = PromptBuilder.userContent(kind: .say, screenshot: jpeg, transcript: transcript, minutes: settings.transcriptMinutes) else {
                if auto { return }
                showNothingHeard()
                return
            }
            Log.app.info("say: \(transcript.count, privacy: .public) transcript chars, screenshot: \(jpeg != nil, privacy: .public), auto: \(auto, privacy: .public)")
            overlay.clearCard()
            coordinator.ask(content, auto: auto)
        }
        guard withScreenshot else { send(nil); return }
        overlay.setCapturing(true)
        captureTask = Task { @MainActor in
            defer {
                if !Task.isCancelled {
                    overlay.setCapturing(false)
                    captureTask = nil
                }
            }
            let jpeg = try? await screenshots.captureJPEG(displayContaining: center)
            guard !Task.isCancelled else { return }
            if jpeg == nil { Log.app.error("say: screenshot failed; asking with transcript only") }
            send(jpeg)
        }
    }

    /// Skipped while an answer is streaming (the card would sit next to it); that answer stays as is.
    @MainActor
    private func showNothingHeard() {
        guard let overlay, let coordinator, let listen else { return }
        if case .streaming = coordinator.state { return }
        overlay.showCard(StatusCard(title: "Nothing heard yet",
            message: listen.isActive ? "Listening, nothing transcribed yet." : "Start Listen first."))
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
