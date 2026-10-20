import AppKit
import GlassCore

@MainActor
final class MenuBarController {
    private let statusItem: NSStatusItem
    private var testPanel: OverlayPanel?
    private let menu = NSMenu()
    private let titleItem: NSMenuItem
    private let permissions = PermissionsCoordinator()
    private var settingsItem: NSMenuItem?
    private var settingsPane: PrivacyPane = .screenRecording
    private var probeRunning = false

    init() {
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
        let debugItem = NSMenuItem(title: "Debug", action: nil, keyEquivalent: "")
        let debugMenu = NSMenu(title: "Debug")
        let testItem = NSMenuItem(title: "Show test panel", action: #selector(toggleTestPanel), keyEquivalent: "")
        testItem.target = self
        debugMenu.addItem(testItem)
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
