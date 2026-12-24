import AppKit
import TishkaCore

/// Esc twice in a row stops a task. It listens only while one runs: a global monitor for keys that
/// go to other apps, and a local one for keys that go to Tishka's own windows, which a global
/// monitor never sees.
@MainActor final class EscMonitor {
    private var monitors: [Any] = []
    private var presses = DoublePress()

    func start(_ onStop: @escaping @MainActor () -> Void) {
        stop()
        presses = DoublePress()
        let seen: (NSEvent) -> Void = { [weak self] event in
            guard let self, Self.counts(keyCode: event.keyCode, modifiers: event.modifierFlags, isRepeat: event.isARepeat,
                                        tag: event.cgEvent?.getIntegerValueField(.eventSourceUserData) ?? 0),
                  self.presses.press(at: event.timestamp) else { return }
            onStop()
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: seen) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { seen($0); return $0 }) { monitors.append(local) }
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    /// A press of Esc by the user's own finger: not the repeat of a held key, not ⌘⎋ (that answers
    /// a question), and not an Esc Tishka pressed himself.
    nonisolated static func counts(keyCode: UInt16, modifiers: NSEvent.ModifierFlags, isRepeat: Bool, tag: Int64) -> Bool {
        keyCode == 53 && !isRepeat && tag != NativeInput.tag && modifiers.intersection([.command, .option, .control, .shift]).isEmpty
    }
}
