import AppKit
import GlassCore

@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private let overlay: OverlayController
    private let menu = NSMenu()
    private let titleItem: NSMenuItem
    private let permissions = PermissionsCoordinator()
    private var settingsItem: NSMenuItem?
    private var settingsPane: PrivacyPane = .screenRecording
    private var probeRunning = false

    private let onOpenGlassSettings: () -> Void

    init(overlay: OverlayController, onOpenSettings: @escaping () -> Void) {
        self.overlay = overlay
        self.onOpenGlassSettings = onOpenSettings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(
            systemSymbolName: "circle.lefthalf.filled",
            accessibilityDescription: "Glass"
        )

        let title = NSMenuItem(title: "Glass \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")", action: nil, keyEquivalent: "")
        title.isEnabled = false
        titleItem = title
        menu.addItem(title)
        menu.addItem(.separator())
        let toggleItem = NSMenuItem(title: "Show/Hide Glass", action: #selector(toggleOverlay), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)
        let sessionItem = NSMenuItem(title: "New session", action: #selector(newSession), keyEquivalent: "")
        sessionItem.target = self
        menu.addItem(sessionItem)
        menu.addItem(.separator())
        let prefsItem = NSMenuItem(title: "Settings…", action: #selector(openGlassSettings), keyEquivalent: ",")
        prefsItem.target = self
        menu.addItem(prefsItem)
        menu.addItem(.separator())
        let debugItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        let debugMenu = NSMenu(title: "Debug")
        let probeItem = NSMenuItem(title: "Audio probe (10 s)", action: #selector(runAudioProbe), keyEquivalent: "")
        probeItem.target = self
        debugMenu.addItem(probeItem)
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

    @objc private func toggleOverlay() {
        overlay.toggleVisibility()
    }

    @objc private func openGlassSettings() {
        onOpenGlassSettings()
    }

    @objc private func newSession() {
        overlay.newSession()
    }

    // MARK: Audio probe

    @objc func runAudioProbe() {
        guard !probeRunning else { return }
        probeRunning = true
        Task { @MainActor in
            await self.probe()
            self.probeRunning = false
        }
    }

    @MainActor private func probe() async {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        titleItem.title = "Glass \(version)"
        if !permissions.screenRecordingGranted() {
            permissions.requestScreenRecording()
            Log.audio.error("screen recording not granted")
            showPermissionProblem("Screen Recording permission needed", pane: .screenRecording)
            return
        }
        var withMic = true
        if permissions.microphoneStatus() != .authorized {
            let granted = await permissions.requestMicrophone()
            if !granted {
                withMic = false
                Log.audio.error("microphone not granted; continuing with system audio only")
            }
        }
        let service = AudioCaptureService()
        let stats = AudioProbeStats()
        service.onBuffer = { source, buffer in stats.add(source, buffer) }
        do {
            try await service.start(captureMicrophone: withMic)
        } catch {
            Log.audio.error("capture failed to start: \(error.localizedDescription, privacy: .public)")
            showPermissionProblem("Audio capture failed to start", pane: .screenRecording)
            return
        }
        Log.audio.info("probe running for 10 s")
        let sources: [(AudioSource, String)] = withMic ? [(.them, "them"), (.me, "me")] : [(.them, "them")]
        for second in 1...10 {
            try? await Task.sleep(for: .seconds(1))
            for (src, name) in sources {
                let w = stats.drainWindow(src)
                Log.audio.info("t=\(second, privacy: .public)s \(name, privacy: .public) rms=\(w.mean, format: .fixed(precision: 4), privacy: .public) buffers=\(w.n, privacy: .public)")
            }
        }
        await service.stop()
        for (src, name) in sources {
            let s = stats.summary(src)
            let mean = s.count > 0 ? s.sum / Float(s.count) : 0
            Log.audio.info("probe summary \(name, privacy: .public): maxRMS=\(s.max, format: .fixed(precision: 4), privacy: .public) meanRMS=\(mean, format: .fixed(precision: 4), privacy: .public) buffers=\(s.count, privacy: .public)")
        }
        if !withMic { Log.audio.info("probe summary me: skipped (microphone not granted)") }
    }

    private func showPermissionProblem(_ message: String, pane: PrivacyPane) {
        titleItem.title = message
        settingsPane = pane
        if settingsItem == nil {
            let item = NSMenuItem(title: "Open System Settings…", action: #selector(openSettings), keyEquivalent: "")
            item.target = self
            menu.insertItem(item, at: 1)
            settingsItem = item
        }
    }

    @objc private func openSettings() {
        permissions.openSystemSettings(settingsPane)
    }
}
