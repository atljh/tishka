import Foundation

public struct KeyModifiers: OptionSet, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let command = KeyModifiers(rawValue: 1)
    public static let control = KeyModifiers(rawValue: 2)
    public static let option = KeyModifiers(rawValue: 4)
    public static let shift = KeyModifiers(rawValue: 8)
    public static let function = KeyModifiers(rawValue: 16)
}

/// A key press as the model (or the user) writes it: "cmd+t", "ctrl+shift+Tab", "Return", "Page_Down".
public struct KeyCombo: Sendable, Equatable {
    public var modifiers: KeyModifiers
    /// The key in one spelling: "return", "tab", "pagedown", "f5", or the character it types ("a", ",").
    /// nil: modifiers only.
    public var key: String?
    public init(modifiers: KeyModifiers = [], key: String? = nil) { self.modifiers = modifiers; self.key = key }

    /// Case and underscores are ignored, empty parts are dropped, and the last key named is the one
    /// pressed. Throws `HandsError` for a part that is neither a modifier nor a key.
    public static func parse(_ text: String) throws -> KeyCombo {
        var combo = KeyCombo()
        var parts = text.split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        // "+" separates, so the plus key itself can only be the tail: "cmd++".
        if text.hasSuffix("++") || text.trimmingCharacters(in: .whitespaces) == "+" { parts.append("plus") }
        for part in parts where !part.isEmpty {
            let name = part.count > 1 ? part.replacingOccurrences(of: "_", with: "") : part
            if let modifier = modifierNames[name] {
                combo.modifiers.insert(modifier)
            } else if let key = keyName(name) {
                combo.key = key
            } else {
                throw HandsError("unknown key \(name.clipped(20))")
            }
        }
        // On a Mac's keyboard Fn turns Delete into forward delete. A synthetic Fn does not, so the key is named outright.
        // With a letter it is a shortcut of the system's own that would be judged as that letter, so it is never pressed.
        if combo.modifiers.remove(.function) != nil, combo.key == "backspace" { combo.key = "forwarddelete" }
        return combo
    }

    private static func keyName(_ name: String) -> String? {
        let name = aliases[name] ?? name
        if fixedCodes[name] != nil { return name }
        guard name.count == 1, let c = name.first, !c.isWhitespace, c.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7F }) else { return nil }
        return name
    }

    /// One spelling per combo, for the risk rules: "super+BackSpace" is "cmd+delete", "KP_Enter" is
    /// "return". It is read off the parsed combo, so what the rules judge is what gets pressed.
    /// Modifiers come in a fixed order, and both delete keys count as one.
    public var normalized: String { written(plain) }

    /// The same without its modifiers.
    var plain: String { ["backspace": "delete", "forwarddelete": "delete", "kpenter": "return"][key ?? ""] ?? key ?? "" }

    /// It types a character rather than doing something.
    var isLetter: Bool { plain.count == 1 && modifiers.isDisjoint(with: [.command, .control]) }

    /// As the user reads it: "cmd+Delete", "Return", "ctrl+c". Never the way the model spelled it, which can hold more.
    var shown: String { written(plain.count > 1 ? plain.prefix(1).uppercased() + plain.dropFirst() : plain) }

    private func written(_ key: String) -> String {
        let held = [(KeyModifiers.command, "cmd"), (.control, "ctrl"), (.option, "alt"), (.shift, "shift")].filter { modifiers.contains($0.0) }.map(\.1)
        return (key.isEmpty ? held : held + [key]).joined(separator: "+")
    }

    static let modifierNames: [String: KeyModifiers] = [
        "cmd": .command, "command": .command, "super": .command, "meta": .command, "win": .command,
        "ctrl": .control, "control": .control, "alt": .option, "option": .option, "opt": .option,
        "shift": .shift, "fn": .function,
    ]

    /// Other names for the same key. "Delete" is the key a Mac's keyboard calls Delete (backspace);
    /// the other one is "ForwardDelete", or Fn with Delete.
    static let aliases: [String: String] = [
        "enter": "return", "esc": "escape", "delete": "backspace", "del": "backspace", "prior": "pageup", "pgup": "pageup",
        "next": "pagedown", "pgdn": "pagedown", "arrowleft": "left", "arrowright": "right", "arrowdown": "down", "arrowup": "up",
        "plus": "+", "minus": "-", "comma": ",", "period": ".", "slash": "/", "backslash": "\\", "semicolon": ";",
        "apostrophe": "'", "quote": "'", "grave": "`", "backtick": "`", "equal": "=", "equals": "=",
        "bracketleft": "[", "bracketright": "]",
    ]

    /// Mac virtual key codes of the keys that sit in the same place on every layout.
    public static let fixedCodes: [String: UInt16] = [
        "return": 36, "kpenter": 76, "tab": 48, "space": 49, "backspace": 51, "escape": 53, "forwarddelete": 117,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111, "f13": 105, "f14": 107, "f15": 113, "f16": 106, "f17": 64, "f18": 79, "f19": 80, "f20": 90,
    ]

    /// Where the character keys sit on a US keyboard: the fallback when the active layout has no key for a character.
    public static let ansiCodes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25,
        "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
        "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
    ]

    /// The same, for characters that need Shift there.
    public static let ansiShiftedCodes: [String: UInt16] = [
        "+": 24, "_": 27, "}": 30, "{": 33, "\"": 39, ":": 41, "|": 42, "<": 43, "?": 44, ">": 47, "~": 50,
        "!": 18, "@": 19, "#": 20, "$": 21, "^": 22, "%": 23, "(": 25, "&": 26, "*": 28, ")": 29,
    ]
}
