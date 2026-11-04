import Foundation
import Carbon.HIToolbox

public enum HotkeyRecordingError: Error, Equatable {
    case needsModifier

    public var message: String {
        switch self {
        case .needsModifier: "Include at least one of ⌘, ⌃ or ⌥."
        }
    }
}

public extension Hotkey.Modifiers {
    init(command: Bool, shift: Bool, option: Bool, control: Bool) {
        var m: Hotkey.Modifiers = []
        if command { m.insert(.command) }
        if shift { m.insert(.shift) }
        if option { m.insert(.option) }
        if control { m.insert(.control) }
        self = m
    }
}

public extension Hotkey {
    /// Maps a captured key-down to a binding. Shift alone is not enough: a global combo needs
    /// ⌘, ⌃ or ⌥ so it can't hijack ordinary typing.
    static func recorded(keyCode: UInt32, modifiers: Modifiers) -> Result<Hotkey, HotkeyRecordingError> {
        guard !modifiers.isDisjoint(with: [.command, .control, .option]) else { return .failure(.needsModifier) }
        return .success(Hotkey(keyCode: keyCode, modifiers: modifiers))
    }

    /// True for the bare Escape key, which cancels recording.
    static func isCancel(keyCode: UInt32, modifiers: Modifiers) -> Bool {
        keyCode == UInt32(kVK_Escape) && modifiers.isEmpty
    }
}

public extension HotkeyError {
    var message: String {
        switch self {
        case .duplicate(let other): "Already used by \"\(other.displayName)\"."
        }
    }
}
