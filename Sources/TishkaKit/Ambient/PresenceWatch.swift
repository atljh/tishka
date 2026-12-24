import AppKit
import TishkaCore

/// Whether anybody can be at the Mac: the system announces a locked screen, a dark display, sleep
/// and a switch to another user, and their ends. Listening costs nothing until one happens.
// ponytail: an unlock is believed to be announced. Should one be lost, he stays quiet until the
// next lock and unlock; ask CGSessionCopyCurrentDictionary at a deadline if that ever shows.
@MainActor
final class PresenceWatch: NSObject {
    private var onChange: (@MainActor (Absence, Bool) -> Void)?

    private static let workspace: [Notification.Name: (Absence, Bool)] = [
        NSWorkspace.screensDidSleepNotification: (.displayAsleep, true),
        NSWorkspace.screensDidWakeNotification: (.displayAsleep, false),
        NSWorkspace.willSleepNotification: (.systemAsleep, true),
        NSWorkspace.didWakeNotification: (.systemAsleep, false),
        NSWorkspace.sessionDidResignActiveNotification: (.switchedOut, true),
        NSWorkspace.sessionDidBecomeActiveNotification: (.switchedOut, false),
    ]
    /// The login window's own announcements; there is no other notice of the screen locking.
    private static let lock: [Notification.Name: (Absence, Bool)] = [
        Notification.Name("com.apple.screenIsLocked"): (.locked, true),
        Notification.Name("com.apple.screenIsUnlocked"): (.locked, false),
    ]

    func start(_ onChange: @escaping @MainActor (Absence, Bool) -> Void) {
        guard self.onChange == nil else { return }
        self.onChange = onChange
        for name in Self.workspace.keys {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(changed(_:)), name: name, object: nil)
        }
        for name in Self.lock.keys {
            // Delivered at once: by default these wait until the app is active, and this app never is.
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(changed(_:)), name: name, object: nil,
                                                                suspensionBehavior: .deliverImmediately)
        }
    }

    func stop() {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
        onChange = nil
    }

    @objc private func changed(_ notification: Notification) {
        guard let (reason, on) = Self.workspace[notification.name] ?? Self.lock[notification.name] else { return }
        // A Mac can fall asleep without saying so first. Waking then still ends an absence.
        if notification.name == NSWorkspace.didWakeNotification { onChange?(.systemAsleep, true) }
        onChange?(reason, on)
    }
}
