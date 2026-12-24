import Foundation

/// Why nobody is at the Mac. The system announces when each begins and ends, so none needs watching.
public enum Absence: Sendable, Hashable { case locked, displayAsleep, systemAsleep, switchedOut }

// Water and bedtime: two nudges on wall-clock windows.
//
// Nothing here runs on a period shorter than the nudge's own. Each window has one moment at which
// it is looked at: its end. If you are away at that moment, with the screen still on, that nudge
// is skipped and the next window begins. Nothing announces that you sat down again, and looking
// for you every minute would be the polling loop this app does not have.
//
// ponytail: idle time is read at those moments only. Stepping away and coming back before one,
// with the screen never locked or dark, does not restart the water window, and the first nudge
// after such an absence comes at the end of the window you came back in, not a full one later.
// Sample idle time on a slow timer if that ever matters.
extension AmbientEngine {
    /// No key press or pointer move for this long means you are away.
    static let awayAfter: TimeInterval = 180
    static let waterEvery: TimeInterval = 45 * 60
    static let bedEvery: TimeInterval = 20 * 60
    /// Bedtime nudges come from midnight until this hour.
    static let nightEnds = 5

    /// The screen locked or went dark, the Mac fell asleep, another user took over; or it ended.
    public func absence(_ reason: Absence, _ on: Bool) {
        let wasHere = absences.isEmpty
        if on { absences.insert(reason) } else { absences.remove(reason) }
        guard started, absences.isEmpty != wasHere else { return }
        let now = now()
        if absences.isEmpty {
            // Back: time away does not count towards the next glass of water.
            if settings.water { waterCheckAt = now + Self.waterEvery }
            if settings.bed { bedCheckAt = max(now, lastBedNudge + Self.bedEvery) }
            tick()
        } else {
            waterCheckAt = nil
            bedCheckAt = nil
            reschedule()
        }
    }

    /// Nobody is there: the system said so, or nothing was touched for three minutes.
    var isAway: Bool { !absences.isEmpty || ports.idleSeconds() >= Self.awayAfter }

    func checkBreaks(_ now: Date) {
        if let at = waterCheckAt, now >= at {
            waterCheckAt = now + Self.waterEvery
            if !isAway { say(tr("Water break", "Пора попить воды"), icon: .glass) }
        }
        if let at = bedCheckAt, now >= at {
            let hour = calendar.component(.hour, from: now)
            if hour >= Self.nightEnds {
                bedCheckAt = calendar.nextDate(after: now, matching: DateComponents(hour: 0), matchingPolicy: .nextTime)
                    ?? now + 3600
            } else {
                bedCheckAt = now + Self.bedEvery
                if !isAway {
                    lastBedNudge = now
                    say(Self.bedLine(hour: hour), icon: .moon)
                }
            }
        }
    }

    nonisolated static func bedLine(hour: Int) -> String {
        switch hour {
        case 0: tr("It's midnight. Bed?", "Уже полночь. Спать?")
        case 1: tr("It's 1 am. Bed?", "Уже час ночи. Спать?")
        default: tr("It's \(hour) am. Bed?", "Уже \(hour) часа ночи. Спать?")
        }
    }
}
