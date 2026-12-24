import EventKit
import Foundation
import TishkaCore

/// The calendar, read through EventKit off the main thread.
actor CalendarProbe {
    /// The Info.plist text macOS shows when it asks for the calendar; without it, asking is refused.
    static let usageKey = "NSCalendarsFullAccessUsageDescription"

    private var store: EKEventStore?

    /// Whether events can be read. Reading this prompts nothing.
    static var access: CalendarAccess {
        access(status: EKEventStore.authorizationStatus(for: .event),
               canAsk: Bundle.main.object(forInfoDictionaryKey: usageKey) != nil)
    }

    static func access(status: EKAuthorizationStatus, canAsk: Bool) -> CalendarAccess {
        switch status {
        case .fullAccess: .granted
        case .notDetermined: canAsk ? .notDetermined : .needsBundle
        default: .denied   // refused, restricted, or allowed to add events only
        }
    }

    /// The timed events between two moments, reduced to what may be shown. nil: the calendar
    /// cannot be read. Never asks for access: only a click of the user's does (`Permissions.allow`).
    func events(from start: Date, to end: Date) -> [MeetingEvent]? {
        guard Self.access == .granted else { return nil }
        // Kept, because it is the store that announces changes; made only once access is there,
        // because one made earlier sees no events.
        let store = self.store ?? EKEventStore()
        self.store = store
        let found = store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: nil))
        return found.compactMap(Self.meeting)
    }

    private static func meeting(_ event: EKEvent) -> MeetingEvent? {
        guard let start = event.startDate else { return nil }
        return MeetingEvent(id: event.eventIdentifier ?? event.calendarItemIdentifier, title: event.title, start: start,
                            allDay: event.isAllDay, cancelled: event.status == .canceled,
                            declined: event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined,
                            url: event.url?.absoluteString, location: event.location, notes: event.notes)
    }
}
