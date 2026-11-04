import Testing
import CoreGraphics
import Foundation
@testable import GlassCore

struct SettingsStoreTests {
    private func suite() -> (UserDefaults, String) {
        let name = "glass.tests.\(UUID())"
        return (UserDefaults(suiteName: name)!, name)
    }

    @Test func roundTrip() throws {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        let store = SettingsStore(defaults: d)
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
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        #expect(SettingsStore(defaults: d).load() == Settings())
    }

    @Test func toleratesMissingFields() {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        d.set(Data(#"{"model":"x"}"#.utf8), forKey: "glass.settings")
        let loaded = SettingsStore(defaults: d).load()
        #expect(loaded.model == "x")
        #expect(loaded.effort == .low)
    }

    @Test func corruptDataReturnsDefaults() {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        d.set(Data("garbage".utf8), forKey: "glass.settings")
        #expect(SettingsStore(defaults: d).load() == Settings())
    }

    @Test func workspaceIDDefaultsEmptyAndRoundTrips() {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        d.set(Data(#"{"model":"x"}"#.utf8), forKey: "glass.settings")
        let store = SettingsStore(defaults: d)
        var s = store.load()
        #expect(s.workspaceID == "")
        s.workspaceID = "wrkspc_abc"
        store.save(s)
        #expect(store.load().workspaceID == "wrkspc_abc")
    }

    @Test func contextRoundTripsAndOldSettingsDecode() {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        d.set(Data(#"{"model":"x"}"#.utf8), forKey: "glass.settings")
        let store = SettingsStore(defaults: d)
        var s = store.load()
        #expect(s.resumeContext == "")
        #expect(s.companyContext == "")
        s.resumeContext = "R"
        s.companyContext = "C"
        store.save(s)
        #expect(store.load().resumeContext == "R")
        #expect(store.load().companyContext == "C")
    }

    @Test func badValueKeepsOtherKeys() {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        d.set(Data(#"{"model":"x","backend":"bogus","overlayOpacity":0.5}"#.utf8), forKey: "glass.settings")
        let loaded = SettingsStore(defaults: d).load()
        #expect(loaded.model == "x")
        #expect(loaded.backend == .api)
        #expect(loaded.overlayOpacity == 0.5)
    }

    @Test func partialHotkeysFilledFromDefaults() throws {
        let (d, name) = suite()
        defer { d.removePersistentDomain(forName: name) }
        let custom = Hotkey.parse("cmd+opt+j")!
        let partial = HotkeyBindings(map: [.toggle: custom])
        let blob = try JSONEncoder().encode(["hotkeys": partial])
        d.set(blob, forKey: "glass.settings")
        let loaded = SettingsStore(defaults: d).load()
        #expect(loaded.hotkeys.map[.toggle] == custom)
        #expect(loaded.hotkeys.map[.say] == HotkeyBindings.defaults.map[.say])
    }
}
