import AppKit
import TishkaCore
import notify

/// Watches the dictation key from anywhere: a modifier held by itself.
///
/// Two event monitors, because a global one never sees keys that go to Tishka's own windows.
/// Modifier changes reach a global monitor without any permission; ordinary key presses (which
/// make the hold a shortcut) arrive only with Accessibility, so those are watched just while
/// they matter. Monitors installed before Accessibility was granted can stay deaf: they are
/// installed again when the grant changes.
@MainActor final class KeyMonitor {
    /// The key went down by itself, at this time stamp.
    var onDown: ((TimeInterval) -> Void)?
    var onUp: ((TimeInterval) -> Void)?
    /// Another key was pressed while it was held: a shortcut, not a dictation.
    var onCancel: (() -> Void)?
    /// A key was pressed while nothing was held.
    var onTyped: (() -> Void)?

    private var key: HoldKey.Key?
    private var state = HoldKey()
    private var watchingKeys = false
    private var modifierMonitors: [Any] = []
    private var keyMonitors: [Any] = []
    private var grants: Int32 = NOTIFY_TOKEN_INVALID

    /// Start watching `key`, or change which key is watched.
    func start(key: HoldKey.Key) {
        guard key != self.key else { return }
        self.key = key
        state = HoldKey()
        install()
        if grants == NOTIFY_TOKEN_INVALID {
            // The system says so whenever a privacy grant changes; nothing has to poll for it.
            notify_register_dispatch("com.apple.tcc.access.changed", &grants, .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.install() }
            }
        }
    }

    func stop() {
        key = nil
        state = HoldKey()
        install()
        if grants != NOTIFY_TOKEN_INVALID { notify_cancel(grants) }
        grants = NOTIFY_TOKEN_INVALID
    }

    /// Watch ordinary key presses too, or stop.
    func watchKeys(_ on: Bool) {
        guard on != watchingKeys else { return }
        watchingKeys = on
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = on && key != nil ? monitors(for: .keyDown) : []
    }

    private func install() {
        (modifierMonitors + keyMonitors).forEach(NSEvent.removeMonitor)
        modifierMonitors = key == nil ? [] : monitors(for: .flagsChanged)
        keyMonitors = key == nil || !watchingKeys ? [] : monitors(for: .keyDown)
    }

    private func monitors(for events: NSEvent.EventTypeMask) -> [Any] {
        let global = NSEvent.addGlobalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: events) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
        return [global, local].compactMap { $0 }
    }

    private func handle(_ event: NSEvent) {
        guard let key else { return }
        // Keys Tishka presses himself (the ⌘V of a paste, his hands typing) are not the user's.
        let source = event.cgEvent
        let own = source?.getIntegerValueField(.eventSourceUserData) == Paster.tag
            || source?.getIntegerValueField(.eventSourceUnixProcessID) == Int64(getpid())
        let change: HoldKey.Event?
        if event.type == .flagsChanged {
            change = own ? nil : state.flagsChanged(key: key, keyCode: event.keyCode, flags: event.modifierFlags.rawValue)
        } else {
            change = state.keyDown(keyCode: event.keyCode, own: own)
        }
        switch change {
        case .down: onDown?(event.timestamp)
        case .up: onUp?(event.timestamp)
        case .cancel: onCancel?()
        case .typed: onTyped?()
        case nil: break
        }
    }
}
