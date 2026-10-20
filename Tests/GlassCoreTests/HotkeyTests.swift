import Testing
import Foundation
import Carbon.HIToolbox
@testable import GlassCore

struct HotkeyTests {
    @Test func parseBasic() {
        let h = Hotkey.parse("cmd+shift+space")
        #expect(h?.keyCode == UInt32(kVK_Space))
        #expect(h?.modifiers == [.command, .shift])
    }

    @Test func glyphsEqualWords() {
        #expect(Hotkey.parse("⌘⇧S") != nil)
        #expect(Hotkey.parse("⌘⇧S") == Hotkey.parse("cmd+shift+s"))
    }

    @Test func caseAndAliases() {
        #expect(Hotkey.parse("CTRL+OPT+Left")?.keyCode == UInt32(kVK_LeftArrow))
    }

    @Test func invalidInputs() {
        #expect(Hotkey.parse("shift+") == nil)
        #expect(Hotkey.parse("cmd+foo") == nil)
        #expect(Hotkey.parse("") == nil)
        #expect(Hotkey.parse("space") == nil)
    }

    @Test func display() {
        #expect(HotkeyBindings.defaults.map[.toggle]?.display == "⇧⌘Space")
    }

    @Test func carbonModifiers() {
        let h = Hotkey.parse("cmd+shift+space")!
        #expect(h.carbonModifiers == UInt32(cmdKey | shiftKey))
    }

    @Test func defaultsValid() {
        #expect(HotkeyBindings.defaults.validate().isEmpty)
        #expect(HotkeyBindings.defaults.map.count == HotkeyAction.allCases.count)
    }

    @Test func duplicateRejected() {
        let b = HotkeyBindings.defaults
        let toggle = b.map[.toggle]!
        let r = b.setting(.say, to: toggle)
        guard case .failure(let e) = r else { Issue.record("expected failure"); return }
        #expect(e == .duplicate(of: .toggle))
    }

    @Test func displayNames() {
        let names = HotkeyAction.allCases.map(\.displayName)
        #expect(Set(names).count == names.count)
        #expect(HotkeyAction.toggle.displayName == "Show/Hide")
    }

    @Test func codableRoundTrip() throws {
        let data = try JSONEncoder().encode(HotkeyBindings.defaults)
        #expect(try JSONDecoder().decode(HotkeyBindings.self, from: data) == .defaults)
    }
}
