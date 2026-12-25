import AppKit
import Carbon.HIToolbox
import TishkaCore

/// Types text at the caret of whatever is in front. There is no system call for that, so it is
/// the clipboard, ⌘V, and the clipboard back as it was.
@MainActor final class Paster {
    /// On every key event Tishka posts, so his own key monitors can tell it from the user's.
    static let tag: Int64 = 0x4D49_4E49
    /// Clipboard managers leave items of these types alone: dictated text is not for their history.
    static let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
    static let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private let pasteboard: NSPasteboard
    /// How long the front app gets to read the clipboard before it is put back. Shorter, and
    /// slow apps paste what was there before.
    private let restoreAfter: TimeInterval
    private let front: @MainActor () -> FrontApp?
    private let problem: @MainActor () -> VoiceProblem?
    private let ownField: @MainActor () -> NSTextView?
    private let press: @MainActor () -> Bool
    /// What is on a clipboard, and how long that may take to say.
    private let read: @Sendable (NSPasteboard.Name) -> Contents
    private let readsFor: TimeInterval

    typealias Contents = [[(type: NSPasteboard.PasteboardType, data: Data)]]

    init(pasteboard: NSPasteboard = .general, restoreAfter: TimeInterval = 0.5, readsFor: TimeInterval = 3,
         front: @escaping @MainActor () -> FrontApp? = { Frontmost.app()?.app },
         problem: @escaping @MainActor () -> VoiceProblem? = VoiceAccess.typing,
         ownField: @escaping @MainActor () -> NSTextView? = Paster.keyField,
         press: @escaping @MainActor () -> Bool = Paster.pressPaste,
         read: @escaping @Sendable (NSPasteboard.Name) -> Contents = { Paster.contents(of: $0) }) {
        self.pasteboard = pasteboard; self.restoreAfter = restoreAfter; self.readsFor = readsFor; self.front = front
        self.problem = problem; self.ownField = ownField; self.press = press; self.read = read
    }

    /// Tishka's own text field has the keyboard: text goes straight into it.
    var typesIntoOwnField: Bool { ownField() != nil }

    /// Returns when the text is in and the clipboard is the user's again; or with the reason
    /// nothing was typed, in which case nothing was touched. The one exception: the user has left
    /// `app`, the one the text was dictated into. Then it is on the clipboard, and stays there.
    func paste(_ text: String, into app: FrontApp?) async -> VoiceProblem? { await paste(text, into: app, over: nil) }

    /// - Parameter saved: what is on the clipboard, once it has been read.
    private func paste(_ text: String, into app: FrontApp?, over saved: Contents?) async -> VoiceProblem? {
        let front = self.front()
        guard let app, app.bundleID ?? app.name != nil, front?.bundleID == app.bundleID, front?.name == app.name else {
            pasteboard.clearContents()
            // Without the space that parts it from the dictation before: it will not land behind that one.
            pasteboard.setString(text.trimmingCharacters(in: .whitespaces), forType: .string)
            return .anotherApp
        }
        let problem = self.problem()
        if problem == .secureInput { return problem }
        if let field = ownField() {
            field.insertText(text, replacementRange: field.selectedRange())
            return nil
        }
        if let problem { return problem }

        guard let saved else {
            // Many an app is asked for what was copied in it only now, and it may be slow, or hang: never on the main thread.
            // ponytail: what does not come in time is not put back; type the text key by key if anybody misses it.
            let name = pasteboard.name, read = self.read
            let found = await withLimit(readsFor) { await offMain { read(name) } } ?? []
            return await paste(text, into: app, over: found)   // the user may be elsewhere by now
        }
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: Self.transient)
        item.setData(Data(), forType: Self.concealed)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        let ours = pasteboard.changeCount
        let pressed = press()
        if pressed { try? await Task.sleep(nanoseconds: UInt64(restoreAfter * 1_000_000_000)) }
        // Only if it is still what was put there: anything newer is the user's own copy.
        if pasteboard.changeCount == ours {
            pasteboard.clearContents()
            pasteboard.writeObjects(saved.map { types in
                let item = NSPasteboardItem()
                for (type, data) in types { item.setData(data, forType: type) }
                return item
            })
        }
        return pressed ? nil : .failed
    }

    /// Every flavour of everything on it.
    nonisolated static func contents(of name: NSPasteboard.Name) -> Contents {
        (NSPasteboard(name: name).pasteboardItems ?? []).map { item in
            item.types.compactMap { type in
                // What marks a copied password for the clipboard managers says so by being there, often without any data.
                (item.data(forType: type) ?? (type.rawValue.hasPrefix("org.nspasteboard.") ? Data() : nil)).map { (type, $0) }
            }
        }
    }

    static func keyField() -> NSTextView? {
        (NSApp as NSApplication?)?.keyWindow?.firstResponder as? NSTextView
    }

    /// Press ⌘V. False when the events could not be made.
    static func pressPaste() -> Bool {
        let source = CGEventSource(stateID: .combinedSessionState)
        let key = pasteKey()
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false) else { return false }
        for event in [down, up] {
            event.flags = .maskCommand   // exactly ⌘: a dictation key still held must not join in
            event.setIntegerValueField(.eventSourceUserData, value: tag)
            event.post(tap: .cghidEventTap)
        }
        return true
    }

    /// The key that types "v" for a shortcut in the current keyboard layout. On most layouts,
    /// Russian included, it is where QWERTY has it; on Dvorak it is elsewhere.
    static func pasteKey() -> CGKeyCode {
        let qwerty = CGKeyCode(kVK_ANSI_V)
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return qwerty }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        return data.withUnsafeBytes { bytes -> CGKeyCode in
            guard let layout = bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return qwerty }
            func types(_ key: UInt16, _ modifiers: UInt32) -> String {
                var dead: UInt32 = 0, length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, key, UInt16(kUCKeyActionDown), modifiers, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, characters.count, &length, &characters)
                return status == noErr ? String(utf16CodeUnits: characters, count: length) : ""
            }
            // With ⌘ held first: that is how the shortcut is read, and layouts in another script answer in Latin then.
            let command = UInt32(cmdKey >> 8)
            for modifiers in [command, 0] {
                if types(qwerty, modifiers) == "v" { return qwerty }
                if let key = (0..<UInt16(127)).first(where: { types($0, modifiers) == "v" }) { return CGKeyCode(key) }
            }
            return qwerty
        }
    }
}
