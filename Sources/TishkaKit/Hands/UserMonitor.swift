import AppKit
import TishkaCore

/// The user's own hands while a task of his runs: Esc twice in a row stops it, and he keeps still while they are busy. It
/// listens only then: a global monitor for what goes to other apps, and a local one for what goes to Tishka's own windows,
/// which a global monitor never sees.
@MainActor final class UserMonitor {
    private(set) var user = HandsUser()
    private var monitors: [Any] = []
    private var presses = DoublePress()
    private var held: NSEvent.ModifierFlags = []
    /// Where the pointer was when it last got anywhere.
    private var rested: CGPoint?
    private var onStop: @MainActor () -> Void = {}
    /// Told whenever `user.acts` has gone up.
    var onAct: (@MainActor () -> Void)?

    private static let watched: NSEvent.EventTypeMask = [
        .keyDown, .flagsChanged, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
        .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged,
    ]

    func start(_ onStop: @escaping @MainActor () -> Void) {
        stop()
        (user, presses, held, self.onStop) = (HandsUser(), DoublePress(), [], onStop)
        rested = CGEvent(source: nil)?.location
        if let global = NSEvent.addGlobalMonitorForEvents(matching: Self.watched, handler: { [weak self] in self?.saw($0, elsewhere: true) }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: Self.watched, handler: { [weak self] in self?.saw($0, elsewhere: false); return $0 }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        onStop = {}
        onAct = nil
    }

    /// - Parameter elsewhere: outside Tishka's own windows.
    func saw(_ event: NSEvent, elsewhere: Bool) {
        // Of a click on the menu bar the system says less than of others: then it is where the pointer is.
        let at = event.cgEvent?.location ?? CGEvent(source: nil)?.location
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != NativeInput.tag else { return rested = at }   // his own doing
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
            // The system keeps ⌘Tab to itself: all there is to see of it is that ⌘ went down.
            let now = event.modifierFlags.intersection([.command, .control, .option]), new = now.subtracting(held)
            held = now
            guard !new.isEmpty else { return }
            writes = new == .option   // on many keyboards an @ needs it
        }
        user.last = Date()
        if elsewhere, !moved {
            user.acts += 1
            if writes { user.letters += 1 }
            if let at, [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type) { (user.clicks, user.clicked) = (user.clicks + 1, at) }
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
