import Foundation

/// Follows the dictation key: one modifier held alone. Down, up, or "it was part of a shortcut";
/// and, between holds, whether the user typed anything.
public struct HoldKey: Sendable {
    /// The keys that can be the dictation key.
    public enum Key: String, Sendable {
        case fn, rightOption

        /// `Settings.dictationKey`; anything unknown is fn.
        public init(setting: String) { self = Key(rawValue: setting) ?? .fn }

        /// The key's virtual key code, as `flagsChanged` reports it.
        var code: UInt16 { self == .fn ? 63 : 61 }
        /// Its bit in the event's modifier flags. For Option it is the device bit of the right
        /// key, so the left one neither starts nor keeps a dictation.
        var mask: UInt { self == .fn ? 0x80_0000 : 0x40 }
    }

    /// What a key event meant.
    public enum Event: Sendable, Equatable {
        case down, up
        /// Another key was pressed while it was held: a shortcut, not a dictation.
        case cancel
        /// A key was pressed while nothing was held, or the mouse was: the caret may be anywhere now.
        case typed
    }

    /// What a tap of the Globe key sends after itself; not a key the user pressed.
    static let globeEcho: UInt16 = 179

    private var down = false

    public init() {}

    /// A modifier changed. `flags` are the event's raw modifier flags.
    public mutating func flagsChanged(key: Key, keyCode: UInt16, flags: UInt) -> Event? {
        guard keyCode == key.code else { return nil }   // other modifiers do not matter
        let now = flags & key.mask != 0
        guard now != down else { return nil }           // also swallows the release that follows a cancel
        down = now
        return now ? .down : .up
    }

    /// Any other key went down. `own`: the event is one Tishka posted himself (the ⌘V of a paste).
    public mutating func keyDown(keyCode: UInt16, own: Bool) -> Event? {
        guard !own, keyCode != Self.globeEcho else { return nil }
        guard down else { return .typed }
        down = false
        return .cancel
    }

    /// Volume, brightness, play. On a keyboard set to plain function keys fn makes them, so they
    /// end a hold like any other key; by themselves they type nothing.
    public mutating func mediaKeyDown() -> Event? {
        defer { down = false }
        return down ? .cancel : nil
    }
}
