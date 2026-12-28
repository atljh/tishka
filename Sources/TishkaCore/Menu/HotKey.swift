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
    /// ⌃Space: the chat, ready to type into, from any app; once more, and it is put away. The key of OpenAI's Skydive. Where more
    /// than one input source is in use macOS itself switches them with it, and then it is left to macOS.
    public static let chat = HotKey(.space, .control)
    /// ⌘Space instead, for whoever has taken it from Spotlight for him (`Settings.chatKey`). Never by itself: where Spotlight does
    /// not have it, another launcher mostly does.
    public static let chatCommand = HotKey(.space, .command)
    /// ⌥⇧Space: the same, wherever ⌃Space is not to be had.
    public static let chatToo = HotKey(.space, [.option, .shift])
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
    public var label: String { caps.joined() }

    /// The same, key by key.
    public var caps: [String] {
        var text: [String] = []
        if modifiers.contains(.control) { text.append("⌃") }
        if modifiers.contains(.option) { text.append("⌥") }
        if modifiers.contains(.shift) { text.append("⇧") }
        if modifiers.contains(.command) { text.append("⌘") }
        switch key {
        case .space: text.append(tr("Space", "Пробел"))
        case .m: text.append("M")
        case .q: text.append("Q")
        case .return: text.append("↩")
        case .keypadEnter: text.append("⌤")
        case .escape: text.append("⎋")
        }
        return text
    }
}
