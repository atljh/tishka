import Foundation

/// A key combination, as data: what the menu shows beside a row, and what the shell registers
/// system-wide. One value serves both, so the hint can never name a key that is not the real one.
public struct HotKey: Sendable, Hashable {
    public enum Key: String, Sendable { case space, m, q, `return`, keypadEnter, escape }

    public struct Modifiers: OptionSet, Sendable, Hashable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let control = Modifiers(rawValue: 1)
        public static let option = Modifiers(rawValue: 2)
        public static let shift = Modifiers(rawValue: 4)
        public static let command = Modifiers(rawValue: 8)
    }

    public var key: Key
    public var modifiers: Modifiers
    public init(_ key: Key, _ modifiers: Modifiers) { self.key = key; self.modifiers = modifiers }

    /// ⇧⌘Space: hands-free listening on or off, from any app.
    public static let handsFree = HotKey(.space, [.shift, .command])
    /// ⌥⇧M: mute or unmute the microphone for every app.
    public static let micMute = HotKey(.m, [.option, .shift])
    /// ⌘↩: Allow. Held only while a confirm is armed.
    public static let allow = HotKey(.return, .command)
    /// ⌘ with Enter on the number pad: the same as `allow`.
    public static let allowKeypad = HotKey(.keypadEnter, .command)
    /// ⌘⎋: Cancel. Held only while a confirm is armed.
    public static let cancel = HotKey(.escape, .command)
    /// ⌘Q on the Quit row. A menu key: it works while the menu is open and is never registered system-wide.
    public static let quit = HotKey(.q, .command)

    /// "⇧⌘Space": the modifiers in the order macOS writes them, then the key.
    public var label: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        switch key {
        case .space: text += tr("Space", "Пробел")
        case .m: text += "M"
        case .q: text += "Q"
        case .return: text += "↩"
        case .keypadEnter: text += "⌤"
        case .escape: text += "⎋"
        }
        return text
    }
}
