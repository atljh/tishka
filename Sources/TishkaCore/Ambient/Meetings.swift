import Foundation

/// A timed calendar event, reduced to what may be shown: its title, its start and its call link.
/// Where it takes place and its notes are searched for the link and never leave the probe.
public struct MeetingEvent: Sendable, Equatable {
    /// The calendar's own identifier for the event. With the start it names one occurrence.
    public var id: String
    public var title: String
    public var start: Date
    public var link: String?

    public init(id: String, title: String, start: Date, link: String? = nil) {
        self.id = id; self.title = title; self.start = start; self.link = link
    }

    /// From a calendar record. nil for what is never announced: all-day events, cancelled ones,
    /// and invitations the user declined.
    public init?(id: String, title: String?, start: Date, allDay: Bool, cancelled: Bool, declined: Bool,
                 url: String?, location: String?, notes: String?) {
        guard !allDay, !cancelled, !declined else { return nil }
        self.init(id: id, title: AmbientText.clean(title ?? ""), start: start,
                  link: CallLink.find(in: url, location, notes))
    }

    var key: String { "\(id)@\(Int(start.timeIntervalSince1970))" }
}

/// Whether the calendar can be read.
public enum CalendarAccess: String, Sendable {
    case granted, notDetermined, denied
    /// Asking needs the usage string of the packaged app; this binary has none.
    case needsBundle
}

extension AmbientEngine {
    /// Remind this far ahead of the start.
    static let meetingLead: TimeInterval = 5 * 60
    /// Show the camera this far ahead.
    static let cameraLead: TimeInterval = 2 * 60
    /// A meeting's tile stays this long after the start, so the shell reads the calendar from this far back.
    public static let meetingLinger: TimeInterval = 10 * 60
    /// How far ahead the shell reads the calendar, and how often without being told it changed.
    public static let calendarHorizon: TimeInterval = 24 * 3600
    static let calendarEvery: TimeInterval = 12 * 3600

    /// The timed events from `meetingLinger` ago to `calendarHorizon` ahead, as the calendar has them now.
    public func meetings(_ events: [MeetingEvent]) {
        guard settings.meetings else { return }
        var seen = Set<String>()
        upcoming = events.filter { seen.insert($0.key).inserted }.sorted { $0.start < $1.start }
        // An event that was deleted or moved takes its tile with it.
        for key in shownMeetings.keys.sorted() where !seen.contains(key) { removeMeetingCard(key) }
        advanceMeetings(now())
        reschedule()
    }

    func advanceMeetings(_ now: Date) {
        var next: Date?
        func wake(at date: Date) { if date > now { next = min(next ?? date, date) } }

        upcoming.removeAll { event in
            guard now.timeIntervalSince(event.start) >= Self.meetingLinger else { return false }
            removeMeetingCard(event.key)
            return true
        }
        for event in upcoming {
            let key = event.key, ahead = event.start.timeIntervalSince(now)
            if ahead <= Self.meetingLead {
                let card = Card(id: Self.meetingCardID(key), kind: .meeting, title: meetingTitle(event), at: event.start, url: event.link)
                if shownMeetings[key] != card {
                    shownMeetings[key] = card
                    ports.emit(.card(card))
                }
                // Announced once, and only ahead of time: one already under way gets its tile and nothing else.
                if reminded.updateValue(event.start, forKey: key) == nil, ahead > 0 {
                    let minutes = max(1, Int((ahead / 60).rounded()))
                    let title = AmbientText.short(meetingTitle(event), 20)
                    say(tr("\(title) in \(minutes) min", "\(title) через \(minutes) мин"), icon: .clock, urgent: true)
                }
                wake(at: event.start + Self.meetingLinger)
            } else {
                wake(at: event.start - Self.meetingLead)
            }
            guard settings.cameraCheck, event.link != nil, ahead > 0, cameraChecked[key] == nil else { continue }
            if ahead <= Self.cameraLead {
                cameraChecked[key] = event.start
                ports.emit(.cameraCheck)
                say(tr("Camera check", "Проверка камеры"), urgent: true)
            } else {
                wake(at: event.start - Self.cameraLead)
            }
        }
        // What was announced is remembered until its tile would be gone, so a calendar that
        // briefly loses an event and finds it again does not announce it twice.
        reminded = reminded.filter { now.timeIntervalSince($0.value) < Self.meetingLinger }
        cameraChecked = cameraChecked.filter { now.timeIntervalSince($0.value) < Self.meetingLinger }
        meetingsNext = next
    }

    /// Meetings were switched off: their tiles go at once, and nothing more is read.
    func forgetMeetings() {
        upcoming = []
        shownMeetings = [:]
        meetingsNext = nil
        ports.emit(.removeCards(.meeting))
    }

    private func removeMeetingCard(_ key: String) {
        if shownMeetings.removeValue(forKey: key) != nil { ports.emit(.removeCard(Self.meetingCardID(key))) }
    }

    private func meetingTitle(_ event: MeetingEvent) -> String {
        event.title.isEmpty ? tr("Meeting", "Встреча") : event.title
    }

    static func meetingCardID(_ key: String) -> String { "meeting:" + key }
}
