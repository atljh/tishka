import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct AmbientMeetingsTests {
    private let zoom = "https://us02web.zoom.us/j/123?pwd=x"

    private func rig(camera: Bool = false) -> AmbientRig {
        AmbientRig(AmbientRig.quiet { $0.meetings = true; $0.cameraCheck = camera })
    }

    /// An event `minutes` from the rig's noon.
    private func event(_ title: String = "Standup", in minutes: Double, id: String = "E1", link: String? = nil) -> MeetingEvent {
        MeetingEvent(id: id, title: title, start: AmbientRig.at(12) + minutes * 60, link: link)
    }

    private func reminders(_ rig: AmbientRig) -> [String] { rig.said.filter { $0.icon == .clock }.map(\.text) }
    private func cameraChecks(_ rig: AmbientRig) -> Int { rig.outputs.filter { $0 == .cameraCheck }.count }
    private func removed(_ rig: AmbientRig) -> [String] {
        rig.outputs.compactMap { if case .removeCard(let id) = $0 { id } else { nil } }
    }

    // MARK: The calendar is read on events, not on a loop

    @Test func calendarIsReadAtLaunchAndTwiceADay() {
        let rig = rig()
        #expect(rig.calendarReads == 1)
        rig.advance(11 * 3600)
        #expect(rig.calendarReads == 1)
        rig.advance(3600)
        #expect(rig.calendarReads == 2)
    }

    @Test func aFarEventWakesTheAppExactlyFiveMinutesAhead() {
        let rig = rig()
        rig.engine.meetings([event(in: 30)])
        #expect(rig.outputs.isEmpty)
        #expect(rig.wakeAt == AmbientRig.at(12, 25))
    }

    // MARK: Reminder

    @Test func remindsOnceFiveMinutesAheadWithATile() {
        let rig = rig()
        rig.engine.meetings([event(in: 30, link: zoom)])
        rig.minutes(24.9)
        #expect(rig.outputs.isEmpty)
        rig.minutes(0.1)
        #expect(reminders(rig).count == 1)
        #expect(AmbientRig.isLine(reminders(rig).first, "Standup in 5 min", "Standup через 5 мин"))
        #expect(rig.cards == [Card(id: "meeting:E1@\(Int((AmbientRig.at(12, 30)).timeIntervalSince1970))", kind: .meeting,
                                   title: "Standup", at: AmbientRig.at(12, 30), url: zoom)])

        // The calendar tells of a change, the same event comes back: nothing is said twice.
        rig.engine.meetings([event(in: 30, link: zoom)])
        rig.minutes(4)
        #expect(reminders(rig).count == 1)
        #expect(rig.cards.count == 1)
    }

    @Test func firstSeenCloserSaysTheWholeMinutesLeftAtLeastOne() {
        let rig = rig()
        rig.engine.meetings([event("Design review", in: 3.4, id: "A"), event("Lunch", in: 0.2, id: "B")])
        #expect(reminders(rig).contains { AmbientRig.isLine($0, "Lunch in 1 min", "Lunch через 1 мин") })
        #expect(reminders(rig).contains { AmbientRig.isLine($0, "Design review in 3 min", "Design review через 3 мин") })
    }

    @Test func titleIsCutToTwentyCharactersAndAnUntitledEventGetsAName() {
        let rig = rig()
        rig.engine.meetings([event("Quarterly planning with everyone", in: 4, id: "A"), event("", in: 4, id: "B")])
        #expect(reminders(rig).contains { $0.hasPrefix("Quarterly planning…") })
        #expect(reminders(rig).contains { AmbientRig.isLine($0, "Meeting in 4 min", "Встреча через 4 мин") })
        #expect(rig.cards.first { $0.id.contains("A@") }?.title == "Quarterly planning with everyone", "the tile keeps the whole title")
        #expect(["Meeting", "Встреча"].contains(rig.cards.first { $0.id.contains("B@") }?.title))
    }

    @Test func aMeetingAlreadyUnderWayGetsATileButNoReminderAndNoCamera() {
        let rig = rig(camera: true)
        rig.engine.meetings([event("Standup", in: -4, id: "A", link: zoom), event("Workshop", in: -11, id: "B", link: zoom)])
        #expect(rig.cards.map(\.title) == ["Standup"], "under ten minutes in: a tile; longer ago: nothing")
        #expect(rig.said.isEmpty)
        #expect(cameraChecks(rig) == 0)
    }

    @Test func remindersGetThroughFocus() {
        let rig = rig()
        rig.engine.focus(true)
        rig.take()
        rig.engine.meetings([event(in: 2)])
        #expect(reminders(rig).count == 1)
    }

    // MARK: Which events

    @Test func allDayCancelledAndDeclinedEventsAreSkipped() {
        let start = AmbientRig.at(12, 30)
        func record(allDay: Bool = false, cancelled: Bool = false, declined: Bool = false) -> MeetingEvent? {
            MeetingEvent(id: "E", title: "Offsite", start: start, allDay: allDay, cancelled: cancelled, declined: declined,
                         url: nil, location: "Room 4", notes: "Join: \(zoom) thanks")
        }
        #expect(record(allDay: true) == nil)
        #expect(record(cancelled: true) == nil)
        #expect(record(declined: true) == nil)
        #expect(record() == MeetingEvent(id: "E", title: "Offsite", start: start, link: zoom), "the link is found; where and the notes are dropped")
    }

    @Test func occurrencesAreToldApartByIdentifierAndStartNotByTitle() {
        let rig = rig()
        // Two different events with the same title at the same time, and one event that repeats.
        rig.engine.meetings([event("Sync", in: 4, id: "A"), event("Sync", in: 4, id: "B"),
                             event("Daily", in: 3, id: "R"), event("Daily", in: 4.5, id: "R")])
        #expect(rig.cards.count == 4)
        #expect(Set(rig.cards.map(\.id)).count == 4)
        #expect(reminders(rig).count == 4)

        rig.take()
        rig.engine.meetings([event("Sync", in: 4, id: "A"), event("Sync", in: 4, id: "A")])
        #expect(rig.cards.isEmpty && rig.said.isEmpty, "the same occurrence delivered twice is one")
    }

    // MARK: Camera check

    @Test func cameraCheckComesTwoMinutesAheadOnceAndOnlyForACall() {
        let rig = rig(camera: true)
        rig.engine.meetings([event("Call", in: 30, id: "A", link: zoom), event("Dentist", in: 30, id: "B")])
        rig.minutes(27.9)
        #expect(cameraChecks(rig) == 0)
        rig.minutes(0.1)
        #expect(cameraChecks(rig) == 1, "one check: the dentist has no call link")
        #expect(rig.said.contains { AmbientRig.isLine($0.text, "Camera check", "Проверка камеры") })
        rig.engine.meetings([event("Call", in: 30, id: "A", link: zoom), event("Dentist", in: 30, id: "B")])
        rig.minutes(5)
        #expect(cameraChecks(rig) == 1)
    }

    @Test func cameraCheckIsOptIn() {
        let rig = rig(camera: false)
        rig.engine.meetings([event(in: 10, link: zoom)])
        rig.minutes(9)
        #expect(cameraChecks(rig) == 0)
        rig.engine.settings.cameraCheck = true            // switched on with a minute to go
        #expect(cameraChecks(rig) == 1)
    }

    @Test func cameraCheckGetsThroughFocus() {
        let rig = rig(camera: true)
        rig.engine.focus(true)
        rig.take()
        rig.engine.meetings([event(in: 1.5, link: zoom)])
        #expect(cameraChecks(rig) == 1)
        #expect(rig.said.count == 2, "the reminder and the camera line")
    }

    // MARK: Tiles come and go

    @Test func theTileLeavesTenMinutesAfterTheStart() {
        let rig = rig()
        rig.engine.meetings([event(in: 5)])
        rig.take()
        rig.minutes(14.9)
        #expect(removed(rig).isEmpty)
        rig.minutes(0.1)
        #expect(removed(rig).count == 1)
        #expect(rig.wakeAt == AmbientRig.at(12) + 12 * 3600, "nothing left but the next calendar read")
    }

    @Test func aDeletedOrMovedEventTakesItsTileWithIt() {
        let rig = rig()
        rig.engine.meetings([event(in: 4)])
        let old = rig.cards[0].id
        rig.take()

        rig.engine.meetings([event(in: 20)])              // moved a quarter of an hour later
        #expect(removed(rig) == [old])
        #expect(rig.said.isEmpty)
        rig.minutes(15)
        #expect(reminders(rig).count == 1, "the new time is a new occurrence, with its own reminder")
    }

    @Test func aCalendarThatLosesAnEventForAMomentDoesNotAnnounceItTwice() {
        let rig = rig()
        rig.engine.meetings([event(in: 4)])
        rig.engine.meetings([])
        rig.engine.meetings([event(in: 4)])
        #expect(reminders(rig).count == 1)
        #expect(rig.cards.count == 2, "the tile is back")
    }

    @Test func aRenamedEventUpdatesItsTileQuietly() {
        let rig = rig()
        rig.engine.meetings([event("Standup", in: 4)])
        rig.take()
        rig.engine.meetings([event("Standup (moved online)", in: 4, link: zoom)])
        #expect(rig.cards.map(\.title) == ["Standup (moved online)"])
        #expect(rig.cards.first?.url == zoom)
        #expect(rig.said.isEmpty)
    }

    @Test func switchingMeetingsOffRemovesTheTilesAtOnceAndStopsReading() {
        let rig = rig()
        rig.engine.meetings([event(in: 4)])
        rig.take()
        rig.engine.settings.meetings = false
        #expect(rig.outputs == [.removeCards(.meeting)])
        #expect(rig.wakeAt == nil)

        rig.engine.meetings([event(in: 3)])               // a read that was already on its way
        rig.advance(24 * 3600)
        #expect(rig.outputs == [.removeCards(.meeting)])
        #expect(rig.calendarReads == 1)

        rig.engine.settings.meetings = true
        #expect(rig.calendarReads == 2, "switched on: read at once")
    }
}
