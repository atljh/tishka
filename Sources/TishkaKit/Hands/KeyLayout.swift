import Carbon.HIToolbox
import TishkaCore

/// Which key types a character on the keyboard in use, so that "cmd+a" presses the key that says
/// A on this keyboard, wherever it sits.
struct KeyLayout {
    struct Key: Equatable {
        var code: UInt16
        var shift = false
    }

    /// By the character a key types, alone or with Shift.
    var current: [String: Key] = [:]
    /// The layout to fall back on while the one in use has no Latin letters (Russian, Greek).
    var latin: [String: Key] = [:]
    /// By what a key says while Command is down. A Russian keyboard turns Latin then.
    var command: [String: Key] = [:]
    /// The same while Control is down, a letter key standing for its letter.
    var control: [String: Key] = [:]

    /// The key to press for `name` while `modifiers` are held. nil: no key on this keyboard is it.
    ///
    /// With Command or Control down the system reads the keyboard its own way, and the rules have
    /// judged the shortcut by its letter. So the key pressed is the one the system will then read as
    /// `name`, and never one it reads as some other letter: on a Russian keyboard cmd+й would be
    /// cmd+q, and on a Hebrew one cmd+/ would.
    func key(_ name: String, with modifiers: KeyModifiers = []) -> Key? {
        if let code = KeyCombo.fixedCodes[name] { return Key(code: code) }
        let held = modifiers.contains(.command) ? command : modifiers.contains(.control) ? control : [:]
        if let key = held[name] { return key }
        let letterKeys = Set(held.filter { $0.key.allSatisfy(\.isLetter) }.map(\.value.code))
        let typed = [current[name], latin[name], KeyCombo.ansiCodes[name].map { Key(code: $0) },
                     KeyCombo.ansiShiftedCodes[name].map { Key(code: $0, shift: true) }].compactMap { $0 }
        return typed.first { !letterKeys.contains($0.code) }
    }

    /// The layouts in use right now. Read at each key press: the user can switch at any time.
    @MainActor static func system() -> KeyLayout {
        let layout = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue()
        return KeyLayout(current: keys(of: layout), latin: keys(of: TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue()),
                         command: keys(of: layout, holding: cmdKey), control: keys(of: layout, holding: controlKey))
    }

    /// The character keys of the main block (0...50), plus the two extra ones of JIS keyboards. The
    /// keypad is left out on purpose: "+" is Shift and "=", the key a person would press. So are Return
    /// and Tab: with Control down they say ^M and ^I, and "ctrl+m" would press Return.
    private static let characterKeys = (Array(0...50) + [93, 94]).filter { !KeyCombo.fixedCodes.values.contains($0) }

    /// - Parameter held: `cmdKey` or `controlKey`, to read the layout as the system does with that modifier down.
    @MainActor private static func keys(of source: TISInputSource?, holding held: Int = 0) -> [String: Key] {
        guard let source, let raw = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return [:] }
        let data = Unmanaged<CFData>.fromOpaque(raw).takeUnretainedValue() as Data
        var keys: [String: Key] = [:]
        data.withUnsafeBytes { bytes in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return }
            for shift in [false, true] {
                for code in characterKeys {
                    var dead: UInt32 = 0
                    var length = 0
                    var units = [UniChar](repeating: 0, count: 4)
                    let state = UInt32((held | (shift ? shiftKey : 0)) >> 8)
                    let status = UCKeyTranslate(layout, code, UInt16(kUCKeyActionDown), state, UInt32(LMGetKbdType()),
                                                OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, units.count, &length, &units)
                    guard status == noErr, length == 1, var scalar = UnicodeScalar(units[0]) else { continue }
                    // With Control down a letter key says its control character: ^J for J.
                    if held == controlKey, (0x01...0x1A).contains(scalar.value) { scalar = UnicodeScalar(UInt8(scalar.value + 0x60)) }
                    guard scalar.value > 0x20, scalar.value != 0x7F else { continue }
                    let typed = String(Character(scalar))
                    if keys[typed] == nil { keys[typed] = Key(code: code, shift: shift) }
                }
            }
        }
        return keys
    }
}
