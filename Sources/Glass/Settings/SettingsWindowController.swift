import AppKit
import Carbon.HIToolbox
import Observation
import SwiftUI
import GlassCore

/// State behind the Settings window. Every change reloads from the store (the overlay writes
/// its frame there too), applies the edit, saves, and re-applies live effects.
@MainActor @Observable
final class SettingsModel {
    private(set) var settings: GlassCore.Settings
    private(set) var hasKey = false
    var keyMessage: String?
    private(set) var recording: HotkeyAction?
    private(set) var inputErrors: [HotkeyAction: String] = [:]
    private(set) var registrationErrors: [HotkeyAction: String] = [:]

    @ObservationIgnored private let store: SettingsStore
    @ObservationIgnored private let keychain: Keychain
    @ObservationIgnored private let applyHotkeys: () -> [HotkeyAction: OSStatus]
    @ObservationIgnored private let pauseHotkeys: () -> Void
    @ObservationIgnored private let applyOverlay: () -> Void
    @ObservationIgnored private var monitor: Any?

    init(store: SettingsStore, keychain: Keychain,
         applyHotkeys: @escaping () -> [HotkeyAction: OSStatus],
         pauseHotkeys: @escaping () -> Void,
         applyOverlay: @escaping () -> Void) {
        self.store = store
        self.keychain = keychain
        self.applyHotkeys = applyHotkeys
        self.pauseHotkeys = pauseHotkeys
        self.applyOverlay = applyOverlay
        settings = store.load()
    }

    /// Re-read everything from disk/Keychain (called each time the window opens).
    func refresh() {
        settings = store.load()
        refreshKeyState()
        inputErrors = [:]
        registrationErrors = [:]
    }

    func update(_ edit: (inout GlassCore.Settings) -> Void) {
        var s = store.load()
        edit(&s)
        if s.backend == .cli { s.backend = .api } // CLI backend arrives in Task 18
        store.save(s)
        settings = s
        applyOverlay()
    }

    // MARK: API key

    private func refreshKeyState() {
        let key = (try? keychain.get(account: Keychain.apiKeyAccount)) ?? nil
        hasKey = !(key ?? "").isEmpty
    }

    /// Trims whitespace/newlines (pasted keys often carry one) and stores in the Keychain.
    @discardableResult
    func saveKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return false }
        do {
            try keychain.set(key, account: Keychain.apiKeyAccount)
            hasKey = true
            keyMessage = "Saved ✓"
            Log.app.info("api key saved")
            return true
        } catch {
            keyMessage = "Couldn't save key: \(error.localizedDescription)"
            Log.app.error("api key save failed: \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func removeKey() {
        do {
            try keychain.delete(account: Keychain.apiKeyAccount)
            hasKey = false
            keyMessage = "Key removed"
            Log.app.info("api key removed")
        } catch {
            keyMessage = "Couldn't remove key: \(error.localizedDescription)"
        }
    }

    // MARK: Hotkeys

    func restoreDefaultHotkeys() {
        stopRecording()
        inputErrors = [:]
        update { $0.hotkeys = .defaults }
        reapplyHotkeys()
    }

    func toggleRecording(_ action: HotkeyAction) {
        if recording == action { stopRecording(); return }
        startRecording(action)
    }

    private func startRecording(_ action: HotkeyAction) {
        stopRecording()
        recording = action
        inputErrors[action] = nil
        pauseHotkeys() // so the current global combo reaches us instead of firing
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            let code = UInt32(event.keyCode), flags = event.modifierFlags
            let consumed = MainActor.assumeIsolated { self.handle(keyCode: code, flags: flags) }
            return consumed ? nil : event
        }
    }

    /// Ends recording (if any) and re-registers the global hotkeys.
    func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording != nil else { return }
        recording = nil
        reapplyHotkeys()
    }

    private func handle(keyCode code: UInt32, flags f: NSEvent.ModifierFlags) -> Bool {
        guard let action = recording else { return false }
        let mods = Hotkey.Modifiers(command: f.contains(.command), shift: f.contains(.shift),
                                    option: f.contains(.option), control: f.contains(.control))
        if Hotkey.isCancel(keyCode: code, modifiers: mods) { stopRecording(); return true }
        switch Hotkey.recorded(keyCode: code, modifiers: mods) {
        case .failure(let e):
            inputErrors[action] = e.message
        case .success(let hotkey):
            switch store.load().hotkeys.setting(action, to: hotkey) {
            case .failure(let e):
                inputErrors[action] = e.message
            case .success(let bindings):
                inputErrors[action] = nil
                update { $0.hotkeys = bindings }
                stopRecording()
            }
        }
        return true
    }

    private func reapplyHotkeys() {
        let failures = applyHotkeys()
        let bindings = store.load().hotkeys
        registrationErrors = [:]
        for (action, status) in failures {
            let combo = bindings.map[action]?.display ?? "?"
            registrationErrors[action] = status == OSStatus(eventHotKeyExistsErr)
                ? "\(combo) is already used by another app."
                : "Couldn't register \(combo) (error \(status))."
        }
    }
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    /// Installs the app-wide main menu (Edit + Close) so ⌘V/⌘C/⌘A/⌘W work in any Glass text field
    /// or window; accessory apps still route key equivalents through `NSApp.mainMenu`.
    static func installMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Quit Glass", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let file = NSMenu(title: "File")
        file.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        fileItem.submenu = file
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(redo)
        edit.addItem(.separator())
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    private let model: SettingsModel
    private var window: NSWindow?

    init(store: SettingsStore, keychain: Keychain,
         applyHotkeys: @escaping () -> [HotkeyAction: OSStatus],
         pauseHotkeys: @escaping () -> Void,
         applyOverlay: @escaping () -> Void) {
        model = SettingsModel(store: store, keychain: keychain, applyHotkeys: applyHotkeys,
                              pauseHotkeys: pauseHotkeys, applyOverlay: applyOverlay)
    }

    func show() {
        model.refresh()
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.setActivationPolicy(.regular)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        Log.app.info("settings opened")
    }

    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 380),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = "Glass Settings"
        w.isReleasedWhenClosed = false
        w.sharingType = .none
        w.contentView = NSHostingView(rootView: SettingsView(model: model))
        w.delegate = self
        w.center()
        return w
    }

    func windowWillClose(_ notification: Notification) {
        model.stopRecording()
        NSApp.setActivationPolicy(.accessory)
        Log.app.info("settings closed")
    }
}
