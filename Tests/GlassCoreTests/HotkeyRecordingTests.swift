import Testing
import Foundation
import Carbon.HIToolbox
@testable import GlassCore

struct HotkeyRecordingTests {
    @Test func plainKeyRejected() {
        let r = Hotkey.recorded(keyCode: UInt32(kVK_ANSI_A), modifiers: [])
        #expect(r == .failure(.needsModifier))
    }

    @Test func shiftOnlyRejected() {
        #expect(Hotkey.recorded(keyCode: UInt32(kVK_ANSI_A), modifiers: [.shift]) == .failure(.needsModifier))
    }

    @Test func primaryModifierAccepted() {
        let combos: [Hotkey.Modifiers] = [[.command], [.control], [.option], [.command, .shift]]
        for m in combos {
            let r = Hotkey.recorded(keyCode: UInt32(kVK_ANSI_A), modifiers: m)
            #expect(r == .success(Hotkey(keyCode: UInt32(kVK_ANSI_A), modifiers: m)))
        }
    }

    @Test func modifierInitMapsFlags() {
        #expect(Hotkey.Modifiers(command: true, shift: false, option: true, control: false) == [.command, .option])
        #expect(Hotkey.Modifiers(command: false, shift: false, option: false, control: false).isEmpty)
    }

    @Test func escapeCancelsOnlyWhenBare() {
        #expect(Hotkey.isCancel(keyCode: UInt32(kVK_Escape), modifiers: []))
        #expect(!Hotkey.isCancel(keyCode: UInt32(kVK_Escape), modifiers: [.command]))
        #expect(!Hotkey.isCancel(keyCode: UInt32(kVK_ANSI_A), modifiers: []))
    }

    @Test func duplicateMessageNamesOtherAction() {
        #expect(HotkeyError.duplicate(of: .say).message.contains("What should I say"))
    }
}
