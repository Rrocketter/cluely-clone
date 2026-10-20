import Foundation
import Carbon.HIToolbox

public struct Hotkey: Codable, Hashable, Sendable {
    public struct Modifiers: OptionSet, Codable, Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let command = Modifiers(rawValue: 1 << 0)
        public static let shift = Modifiers(rawValue: 1 << 1)
        public static let option = Modifiers(rawValue: 1 << 2)
        public static let control = Modifiers(rawValue: 1 << 3)
    }

    public var keyCode: UInt32
    public var modifiers: Modifiers

    public init(keyCode: UInt32, modifiers: Modifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// Carbon modifier mask: cmdKey | shiftKey | optionKey | controlKey.
    public var carbonModifiers: UInt32 {
        var m = 0
        if modifiers.contains(.command) { m |= cmdKey }
        if modifiers.contains(.shift) { m |= shiftKey }
        if modifiers.contains(.option) { m |= optionKey }
        if modifiers.contains(.control) { m |= controlKey }
        return UInt32(m)
    }

    /// Glyphs in ⌃⌥⇧⌘ order followed by the key name, e.g. "⇧⌘Space".
    public var display: String {
        var s = ""
        if modifiers.contains(.control) { s += "⌃" }
        if modifiers.contains(.option) { s += "⌥" }
        if modifiers.contains(.shift) { s += "⇧" }
        if modifiers.contains(.command) { s += "⌘" }
        return s + (Self.names[keyCode] ?? "Key\(keyCode)")
    }

    /// Parses e.g. "cmd+shift+space" or "⌘⇧S". Requires at least one modifier.
    public static func parse(_ string: String) -> Hotkey? {
        let parts = string.lowercased().split(separator: "+", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard !parts.isEmpty else { return nil }
        var mods: Modifiers = []
        var key: UInt32?
        for (i, raw) in parts.enumerated() {
            var rest = Substring(raw)
            while let ch = rest.first, let m = glyphs[ch] {
                mods.insert(m)
                rest = rest.dropFirst()
            }
            if i == parts.count - 1 {
                guard !rest.isEmpty, let code = keys[String(rest)] else { return nil }
                key = code
            } else if !rest.isEmpty {
                guard let m = words[String(rest)] else { return nil }
                mods.insert(m)
            }
        }
        guard let key, !mods.isEmpty else { return nil }
        return Hotkey(keyCode: key, modifiers: mods)
    }

    private static let glyphs: [Character: Modifiers] = [
        "⌘": .command, "⇧": .shift, "⌥": .option, "⌃": .control,
    ]

    private static let words: [String: Modifiers] = [
        "cmd": .command, "command": .command,
        "opt": .option, "option": .option, "alt": .option,
        "ctrl": .control, "control": .control,
        "shift": .shift,
    ]

    private static let keys: [String: UInt32] = {
        var k: [String: UInt32] = [
            "space": kVK_Space, "return": kVK_Return, "enter": kVK_Return,
            "left": kVK_LeftArrow, "right": kVK_RightArrow, "up": kVK_UpArrow, "down": kVK_DownArrow,
            "escape": kVK_Escape, "esc": kVK_Escape,
            "←": kVK_LeftArrow, "→": kVK_RightArrow, "↑": kVK_UpArrow, "↓": kVK_DownArrow,
        ].mapValues { UInt32($0) }
        for (name, code) in letterCodes { k[name] = UInt32(code) }
        for (name, code) in digitCodes { k[name] = UInt32(code) }
        for (i, code) in fnCodes.enumerated() { k["f\(i + 1)"] = UInt32(code) }
        return k
    }()

    private static let names: [UInt32: String] = {
        var n: [UInt32: String] = [
            UInt32(kVK_Space): "Space", UInt32(kVK_Return): "Return",
            UInt32(kVK_LeftArrow): "←", UInt32(kVK_RightArrow): "→",
            UInt32(kVK_UpArrow): "↑", UInt32(kVK_DownArrow): "↓",
            UInt32(kVK_Escape): "Esc",
        ]
        for (name, code) in letterCodes { n[UInt32(code)] = name.uppercased() }
        for (name, code) in digitCodes { n[UInt32(code)] = name }
        for (i, code) in fnCodes.enumerated() { n[UInt32(code)] = "F\(i + 1)" }
        return n
    }()

    private static let letterCodes: [(String, Int)] = [
        ("a", kVK_ANSI_A), ("b", kVK_ANSI_B), ("c", kVK_ANSI_C), ("d", kVK_ANSI_D), ("e", kVK_ANSI_E),
        ("f", kVK_ANSI_F), ("g", kVK_ANSI_G), ("h", kVK_ANSI_H), ("i", kVK_ANSI_I), ("j", kVK_ANSI_J),
        ("k", kVK_ANSI_K), ("l", kVK_ANSI_L), ("m", kVK_ANSI_M), ("n", kVK_ANSI_N), ("o", kVK_ANSI_O),
        ("p", kVK_ANSI_P), ("q", kVK_ANSI_Q), ("r", kVK_ANSI_R), ("s", kVK_ANSI_S), ("t", kVK_ANSI_T),
        ("u", kVK_ANSI_U), ("v", kVK_ANSI_V), ("w", kVK_ANSI_W), ("x", kVK_ANSI_X), ("y", kVK_ANSI_Y),
        ("z", kVK_ANSI_Z),
    ]

    private static let digitCodes: [(String, Int)] = [
        ("0", kVK_ANSI_0), ("1", kVK_ANSI_1), ("2", kVK_ANSI_2), ("3", kVK_ANSI_3), ("4", kVK_ANSI_4),
        ("5", kVK_ANSI_5), ("6", kVK_ANSI_6), ("7", kVK_ANSI_7), ("8", kVK_ANSI_8), ("9", kVK_ANSI_9),
    ]

    private static let fnCodes: [Int] = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
    ]
}

public enum HotkeyAction: String, Codable, CaseIterable, Sendable {
    case toggle, say, screenshot, moveLeft, moveRight, moveUp, moveDown

    public var displayName: String {
        switch self {
        case .toggle: "Show/Hide"
        case .say: "What should I say"
        case .screenshot: "Screenshot & ask"
        case .moveLeft: "Move left"
        case .moveRight: "Move right"
        case .moveUp: "Move up"
        case .moveDown: "Move down"
        }
    }
}

public enum HotkeyError: Error, Equatable {
    case duplicate(of: HotkeyAction)
}

public struct HotkeyBindings: Codable, Equatable, Sendable {
    public var map: [HotkeyAction: Hotkey]

    public init(map: [HotkeyAction: Hotkey]) { self.map = map }

    public static let defaults: HotkeyBindings = {
        let cs: Hotkey.Modifiers = [.command, .shift]
        let co: Hotkey.Modifiers = [.control, .option]
        return HotkeyBindings(map: [
            .toggle: Hotkey(keyCode: UInt32(kVK_Space), modifiers: cs),
            .say: Hotkey(keyCode: UInt32(kVK_Return), modifiers: cs),
            .screenshot: Hotkey(keyCode: UInt32(kVK_ANSI_S), modifiers: cs),
            .moveLeft: Hotkey(keyCode: UInt32(kVK_LeftArrow), modifiers: co),
            .moveRight: Hotkey(keyCode: UInt32(kVK_RightArrow), modifiers: co),
            .moveUp: Hotkey(keyCode: UInt32(kVK_UpArrow), modifiers: co),
            .moveDown: Hotkey(keyCode: UInt32(kVK_DownArrow), modifiers: co),
        ])
    }()

    /// Human-readable problems; empty means OK.
    public func validate() -> [String] {
        var problems: [String] = []
        var seen: [Hotkey: HotkeyAction] = [:]
        for action in HotkeyAction.allCases {
            guard let h = map[action] else {
                problems.append("\(action.rawValue) has no shortcut")
                continue
            }
            if h.modifiers.isEmpty {
                problems.append("\(action.rawValue) (\(h.display)) needs at least one modifier")
            }
            if let other = seen[h] {
                problems.append("\(action.rawValue) and \(other.rawValue) both use \(h.display)")
            } else {
                seen[h] = action
            }
        }
        return problems
    }

    public func setting(_ a: HotkeyAction, to h: Hotkey) -> Result<HotkeyBindings, HotkeyError> {
        for other in HotkeyAction.allCases where other != a {
            if map[other] == h { return .failure(.duplicate(of: other)) }
        }
        var copy = self
        copy.map[a] = h
        return .success(copy)
    }
}
