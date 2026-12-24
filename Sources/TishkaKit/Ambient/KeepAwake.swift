import Foundation
import IOKit.pwr_mgt
import TishkaCore

/// Keeps the Mac from falling asleep on its own while a coding session works.
///
/// A power assertion, not a `caffeinate` child: the system drops it by itself if the app dies. It
/// prevents idle sleep only, as `caffeinate -i` does; the display may still sleep, and so does a
/// Mac whose lid is closed. When a session counts as working is the island's business (it forgets
/// a silent one by itself), so there is no timer here.
@MainActor
public final class KeepAwake {
    private let settings: SettingsStore
    private var working = false
    private var assertion = IOPMAssertionID(kIOPMNullAssertionID)

    /// Follows "Keep Mac awake while AI works" live: off releases the Mac at once.
    public init(settings: SettingsStore) {
        self.settings = settings
        settings.observe { [weak self] _, _ in self?.apply() }
    }

    /// Tell it whether any coding session is working right now. Safe to call as often as that is known.
    public func update(working: Bool) {
        self.working = working
        apply()
    }

    /// The Mac is being held awake right now.
    var isHolding: Bool { assertion != IOPMAssertionID(kIOPMNullAssertionID) }

    private func apply() {
        let wanted = working && settings.value.awake
        if wanted, !isHolding {
            var id = IOPMAssertionID(kIOPMNullAssertionID)
            let status = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "\(AppInfo.name): a coding session is working" as CFString, &id)
            if status == kIOReturnSuccess { assertion = id } else { Log.error("keep awake: no power assertion (\(status))") }
        } else if !wanted, isHolding {
            IOPMAssertionRelease(assertion)
            assertion = IOPMAssertionID(kIOPMNullAssertionID)
        }
    }

    deinit {
        if assertion != IOPMAssertionID(kIOPMNullAssertionID) { IOPMAssertionRelease(assertion) }
    }
}
