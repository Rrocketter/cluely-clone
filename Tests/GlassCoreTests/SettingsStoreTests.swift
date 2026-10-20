import Testing
import CoreGraphics
import AppKit
@testable import GlassCore

struct SettingsStoreTests {
    private func suite() -> UserDefaults { UserDefaults(suiteName: "glass.tests.\(UUID())")! }

    @Test func roundTrip() throws {
        let store = SettingsStore(defaults: suite())
        var s = Settings()
        s.backend = .cli
        s.model = "other-model"
        s.effort = .high
        s.cliPath = "/usr/local/bin/claude"
        s.hotkeys = try HotkeyBindings.defaults.setting(.say, to: Hotkey.parse("cmd+opt+j")!).get()
        s.overlayOpacity = 0.6
        s.presetTexts = [.interview: "custom", .sales: "pitch"]
        s.selectedPreset = .meeting
        s.transcriptMinutes = 7
        s.includeScreenshotInSay = true
        s.autoMode = true
        s.launchAtLogin = true
        s.overlayFrame = CGRect(x: 10, y: 20, width: 300, height: 400)
        s.transcriptionEngine = "whisper"
        store.save(s)
        #expect(store.load() == s)
    }

    @Test func missingKeyReturnsDefaults() {
        #expect(SettingsStore(defaults: suite()).load() == Settings())
    }

    @Test func toleratesMissingFields() {
        let d = suite()
        d.set(Data(#"{"model":"x"}"#.utf8), forKey: "glass.settings")
        let loaded = SettingsStore(defaults: d).load()
        #expect(loaded.model == "x")
        #expect(loaded.effort == .low)
    }

    @Test func corruptDataReturnsDefaults() {
        let d = suite()
        d.set(Data("garbage".utf8), forKey: "glass.settings")
        #expect(SettingsStore(defaults: d).load() == Settings())
    }
}
