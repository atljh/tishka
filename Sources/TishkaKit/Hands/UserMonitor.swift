import AppKit
import TishkaCore

/// The user's own hands while a task of his runs: Esc twice in a row stops it, and he keeps still while they are busy. It
/// listens only then: a global monitor for what goes to other apps, and a local one for what goes to Tishka's own windows,
/// which a global monitor never sees.
@MainActor final class UserMonitor {
    private(set) var user = HandsUser()
    /// Where his own key presses got to: another app, or Tishka himself, who has no use for them.
    struct Keys: Equatable { var arrived = 0, lost = 0 }
    var keys = Keys()
    /// Posted with every one of them.
    static let sawHisKey = Notification.Name("TishkaSawHisKey")
    var isListening: Bool { !monitors.isEmpty }
    private var monitors: [Any] = []
    private var presses = DoublePress()
    private var held: NSEvent.ModifierFlags = []
    /// Where the pointer was when it last got anywhere.
    private var rested: CGPoint?
    private var onStop: @MainActor () -> Void = {}
    /// Told whenever `user.acts` has gone up.
    var onAct: (@MainActor () -> Void)?

    private static let watched: NSEvent.EventTypeMask = [
        .keyDown, .flagsChanged, .leftMouseDown, .leftMouseUp, .rightMouseDown, .otherMouseDown, .scrollWheel,
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
    ]

    func start(_ onStop: @escaping @MainActor () -> Void) {
        stop()
        (user, presses, held, self.onStop) = (HandsUser(), DoublePress(), [], onStop)
        rested = CGEvent(source: nil)?.location
        if let global = NSEvent.addGlobalMonitorForEvents(matching: Self.watched, handler: { [weak self] in self?.saw($0, elsewhere: true) }) { monitors.append(global) }
        // A key of his own is no use to his own windows.
        if let local = NSEvent.addLocalMonitorForEvents(matching: Self.watched, handler: { [weak self] in self?.saw($0, elsewhere: false); return Self.isHisKey($0) ? nil : $0 }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        onStop = {}
        onAct = nil
    }

    /// ⌘↩, with either of the two Returns.
    private static func saysYes(_ event: NSEvent) -> Bool {
        event.type == .keyDown && [36, 76].contains(event.keyCode) && event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command
    }
    private static func isHis(_ event: NSEvent) -> Bool { event.cgEvent?.getIntegerValueField(.eventSourceUserData) == NativeInput.tag }
    private static func isHisKey(_ event: NSEvent) -> Bool { event.type == .keyDown && isHis(event) }

    /// - Parameter elsewhere: outside Tishka's own windows.
    func saw(_ event: NSEvent, elsewhere: Bool) {
        let at = event.cgEvent?.location
        if Self.isHisKey(event) {
            if elsewhere { keys.arrived += 1 } else { keys.lost += 1 }
            NotificationCenter.default.post(name: Self.sawHisKey, object: self)
        }
        guard !Self.isHis(event) else { return rested = at }
        if event.type == .leftMouseUp {
            if elsewhere { (user.releases, user.released) = (user.releases + 1, at) }
            return
        }
        let moved = [.mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged].contains(event.type)
        if moved, let at {
            // A mouse on a bad surface trembles by a point or two for ever. A careful hand moves no faster, but it gets somewhere.
            let from = rested ?? at
            guard hypot(at.x - from.x, at.y - from.y) > 3 else { return rested = from }
            rested = at
        }
        // Fingers that only rest on the trackpad scroll nothing.
        if event.type == .scrollWheel, event.scrollingDeltaX == 0, event.scrollingDeltaY == 0 { return }
        var writes = event.type == .keyDown && Self.writes(keyCode: event.keyCode, modifiers: event.modifierFlags)
        if event.type == .flagsChanged {
            // One that goes down is the beginning of a shortcut. ⇧ alone is not: it is there to write with.
            let now = event.modifierFlags.intersection([.command, .control, .option]), new = now.subtracting(held)
            held = now
            guard !new.isEmpty else { return }
            writes = new == .option   // on many keyboards an @ needs it
        }
        user.last = Date()
        if elsewhere, !moved {
            user.acts += 1
            if writes { user.letters += 1 }
            if event.type == .flagsChanged || Self.saysYes(event) { user.signs += 1 }
            if event.type == .scrollWheel { user.scrolls += 1 }
            if let at, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) {
                (user.clicks, user.clicked, user.right) = (user.clicks + 1, at, event.type == .rightMouseDown || event.modifierFlags.contains(.control))
            }
            onAct?()
        }
        if event.type == .keyDown, Self.counts(keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat), presses.press(at: event.timestamp) { onStop() }
    }

    /// Any key while something is being written, but for those that end it or go elsewhere: Return, Enter, Tab, Esc and every shortcut.
    nonisolated static func writes(keyCode: UInt16, modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.isDisjoint(with: [.command, .control]) && ![36, 76, 48, 53].contains(keyCode)
    }

    /// A plain press of Esc: not the repeat of a held key, and not ⌘⎋, which answers a question.
    nonisolated static func counts(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool) -> Bool {
        keyCode == 53 && !isRepeat && modifiers.intersection([.command, .option, .control, .shift]).isEmpty
    }
}
