import EventKit
import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

/// The status only: these never ask for access and never read an event.
@Suite struct CalendarProbeTests {
    @Test func accessFollowsTheSystemsAnswer() {
        #expect(CalendarProbe.access(status: .fullAccess, canAsk: true) == .granted)
        #expect(CalendarProbe.access(status: .fullAccess, canAsk: false) == .granted)
        #expect(CalendarProbe.access(status: .denied, canAsk: true) == .denied)
        #expect(CalendarProbe.access(status: .restricted, canAsk: true) == .denied)
        #expect(CalendarProbe.access(status: .writeOnly, canAsk: true) == .denied, "adding events is not reading them")
    }

    @Test func askingNeedsTheAppBundle() {
        #expect(CalendarProbe.access(status: .notDetermined, canAsk: true) == .notDetermined)
        #expect(CalendarProbe.access(status: .notDetermined, canAsk: false) == .needsBundle)
        #expect(CalendarProbe.usageKey == "NSCalendarsFullAccessUsageDescription")
    }

    @Test func theStatusCanBeReadWithoutAsking() {
        // Outside the app bundle it can never be "ask me": there is no text to ask with.
        #expect(Bundle.main.object(forInfoDictionaryKey: CalendarProbe.usageKey) == nil)
        #expect(CalendarProbe.access != .notDetermined)
    }
}
