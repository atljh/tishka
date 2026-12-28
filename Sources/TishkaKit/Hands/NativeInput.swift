import CoreGraphics
import Foundation
import TishkaCore

/// Synthetic keyboard and pointer events. Each one goes out through `post` and is tagged as
/// Tishka's. Whatever goes down comes back up on every way out of an action, a cancelled one
/// included: a key or a button is never left held.
@MainActor final class NativeInput {
    /// "TSHK", on every event he posts, so his own Esc monitor can tell them from the user's.
    nonisolated static let tag: Int64 = 0x5453_484B

    /// Seconds between events, as the reference's native layer spaced them.
    struct Pace {
        var key = 0.012
        var chunk = 0.008
        /// Before a line break: what the line has set off shows by then.
        var line = 0.040
        var click = 0.040
        var scroll = 0.020
        var drag = 0.016
    }
    nonisolated static let dragSteps = 12

    /// The key for the chat, as the user has chosen it.
    static var chatKey = HotKey.chat

    private let post: (CGEvent) -> Void
    private let layout: @MainActor () -> KeyLayout
    let pace: Pace
    private let source = CGEventSource(stateID: .hidSystemState)

    /// - Parameter post: where events go. Tests collect them instead of sending them to the system.
    init(pace: Pace = Pace(), layout: @escaping @MainActor () -> KeyLayout = KeyLayout.system,
         post: @escaping (CGEvent) -> Void = { $0.post(tap: .cghidEventTap) }) {
        self.pace = pace; self.layout = layout; self.post = post
    }

    // MARK: - Keyboard

    func key(_ combo: KeyCombo, repeats: Int) async throws {
        let (down, up) = try pair(combo)
        for _ in 0..<max(1, repeats) {
            try Task.checkCancellation()
            post(down)
            post(up)
            await rest(pace.key)
        }
    }

    /// Keeps the key down for `seconds`, or until the task is cancelled; then lets go.
    func hold(_ combo: KeyCombo, seconds: Double) async throws {
        let (down, up) = try pair(combo)
        try Task.checkCancellation()
        post(down)
        defer { post(up) }
        try await wait(seconds)
    }

    /// A line break is a Return press. Everything else goes out as the characters themselves, so it
    /// types the same on every keyboard layout.
    /// - Parameters:
    ///   - intoText: whether a text has the keyboard; anything else gets one character at a time.
    ///   - there: whether the keyboard is where it was, asked before every Return and every piece: the first key can
    ///     make a page bring something else forward, and the rest of a long text would go into that.
    func type(_ text: String, intoText: Bool = true, while there: @MainActor () async -> Bool = { true }) async throws {
        let enter = try pair(KeyCombo(key: "return"))
        var begun = false
        func send(_ down: CGEvent, _ up: CGEvent, _ gap: Double) async throws {
            try Task.checkCancellation()
            guard await there() else { throw HandsError("the keyboard went to something else, so the rest was not typed; look again first", partly: begun) }
            try Task.checkCancellation()
            post(down)
            post(up)
            begun = true
            await rest(gap)
        }
        for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if index > 0 {
                await rest(pace.line)
                try await send(enter.down, enter.up, pace.key)
            }
            for chunk in TypingRules.chunks(String(line), intoText: intoText) {
                let units = Array(chunk.utf16)
                // No flags: a modifier the user happens to hold must not turn text into shortcuts.
                let down = try keyEvent(0, down: true, flags: []), up = try keyEvent(0, down: false, flags: [])
                down.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                up.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                try await send(down, up, pace.chunk)
            }
        }
    }

    /// Both halves of a key press, made before either is sent: a press that starts always ends.
    private func pair(_ combo: KeyCombo) throws -> (down: CGEvent, up: CGEvent) {
        guard let name = combo.key else { throw HandsError("no key in that combination") }
        guard let key = layout().key(name, with: combo.modifiers) else { throw HandsError("no key on this keyboard is \(name) in that combination") }
        let held = key.shift ? combo.modifiers.union(.shift) : combo.modifiers
        // Whatever it is called on this keyboard. One of them turns the microphone on for every app.
        guard ![HotKey.handsFree, .chat, .chatToo, .micMute, Self.chatKey].contains(where: { $0.keyCode == key.code && $0.modifiers == held }) else {
            throw HandsError("that shortcut is \(AppInfo.name)'s own, and only the user presses it")
        }
        let flags = Self.flags(held)
        return (try keyEvent(key.code, down: true, flags: flags), try keyEvent(key.code, down: false, flags: flags))
    }

    private func keyEvent(_ code: UInt16, down: Bool, flags: CGEventFlags) throws -> CGEvent {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { throw Self.unmade }
        event.flags = flags
        return tagged(event)
    }

    // MARK: - Pointer

    func move(to point: CGPoint) throws {
        post(try mouse(.mouseMoved, at: point))
    }

    func click(at point: CGPoint, button: MouseButton, count: Int, modifiers: KeyModifiers) async throws {
        let kind: (down: CGEventType, up: CGEventType, button: CGMouseButton)
        switch button {
        case .left: kind = (.leftMouseDown, .leftMouseUp, .left)
        case .right: kind = (.rightMouseDown, .rightMouseUp, .right)
        case .middle: kind = (.otherMouseDown, .otherMouseUp, .center)
        }
        try move(to: point)
        for click in 1...max(1, count) {
            if click > 1 { try await wait(pace.click) }   // after the last there is nothing to wait for
            let down = try mouse(kind.down, at: point, button: kind.button, click: click, modifiers: modifiers)
            let up = try mouse(kind.up, at: point, button: kind.button, click: click, modifiers: modifiers)
            post(down)
            post(up)
        }
    }

    func drag(from: CGPoint, to: CGPoint, modifiers: KeyModifiers) async throws {
        try move(to: from)
        post(try mouse(.leftMouseDown, at: from, modifiers: modifiers))
        var reached = from
        // Let go wherever it got to, also when the task is stopped half way.
        defer { if let up = try? mouse(.leftMouseUp, at: reached, modifiers: modifiers) { post(up) } }
        for step in 1...Self.dragSteps {
            try await wait(pace.drag)
            let part = Double(step) / Double(Self.dragSteps)
            reached = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
            post(try mouse(.leftMouseDragged, at: reached, modifiers: modifiers))
        }
    }

    /// `amount` notches of three lines each.
    func scroll(at point: CGPoint, direction: ScrollDirection, amount: Int, modifiers: KeyModifiers) async throws {
        try move(to: point)
        let lines: (vertical: Int32, horizontal: Int32)
        switch direction {
        case .up: lines = (3, 0)
        case .down: lines = (-3, 0)
        case .left: lines = (0, 3)
        case .right: lines = (0, -3)
        }
        for _ in 0..<max(1, amount) {
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                      wheel1: lines.vertical, wheel2: lines.horizontal, wheel3: 0) else { throw Self.unmade }
            event.flags = Self.flags(modifiers)
            post(tagged(event))
            try await wait(pace.scroll)
        }
    }

    private func mouse(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .left, click: Int = 1,
                       modifiers: KeyModifiers = []) throws -> CGEvent {
        guard let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button) else { throw Self.unmade }
        event.setIntegerValueField(.mouseEventClickState, value: Int64(click))
        event.flags = Self.flags(modifiers)
        return tagged(event)
    }

    // MARK: -

    private func tagged(_ event: CGEvent) -> CGEvent {
        event.setIntegerValueField(.eventSourceUserData, value: Self.tag)
        return event
    }

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds))
    }

    /// The gap after a key. Stopping in the last one stops nothing: every key has gone out.
    private func rest(_ seconds: Double) async { try? await wait(seconds) }

    private static let unmade = HandsError("the system would not make that event")

    static func flags(_ modifiers: KeyModifiers) -> CGEventFlags {
        var flags: CGEventFlags = []
        if modifiers.contains(.command) { flags.insert(.maskCommand) }
        if modifiers.contains(.control) { flags.insert(.maskControl) }
        if modifiers.contains(.option) { flags.insert(.maskAlternate) }
        if modifiers.contains(.shift) { flags.insert(.maskShift) }
        return flags
    }
}
