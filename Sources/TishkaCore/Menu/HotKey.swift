import Foundation

/// A key combination, as data: what the menu shows beside a row, and what the shell registers
/// system-wide. One value serves both, so the hint can never name a key that is not the real one.
public struct HotKey: Sendable, Hashable {
    public enum Key: String, Sendable { case space, m, q, `return`, keypadEnter, escape }

    public var key: Key
    public var modifiers: KeyModifiers
    public init(_ key: Key, _ modifiers: KeyModifiers) { self.key = key; self.modifiers = modifiers }

    /// ⇧⌘Space: hands-free listening on or off, from any app.
    public static let handsFree = HotKey(.space, [.shift, .command])
    /// ⌥⇧Space: the chat, ready to type into, from any app; once more, and it is put away.
    public static let chat = HotKey(.space, [.option, .shift])
    /// ⌥⇧M: mute or unmute the microphone for every app.
    public static let micMute = HotKey(.m, [.option, .shift])
    /// ⌘↩: Allow. Held only while a confirm is armed.
    public static let allow = HotKey(.return, .command)
    /// ⌘ with Enter on the number pad: the same as `allow`.
    public static let allowKeypad = HotKey(.keypadEnter, .command)
    /// ⌘⎋: Cancel. Held only while a confirm is armed.
    public static let cancel = HotKey(.escape, .command)
    /// ⎋: drop the dictation. Held only until it is typed; with ⌥ as well, because that may be the key that is held down to dictate.
    public static let dropDictation = [HotKey(.escape, []), HotKey(.escape, .option)]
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
