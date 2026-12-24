import EventKit
import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

/// A calendar that is not the user's: it counts what it is asked.
private actor FakeCalendar {
    var events: [MeetingEvent]? = []
    var takes = Duration.zero
    private(set) var windows: [(from: Date, to: Date)] = []
    private(set) var mostAtOnce = 0
    private var running = 0

    func set(events: [MeetingEvent]? = [], takes: Duration = .zero) {
        self.events = events
        self.takes = takes
    }

    func read(from: Date, to: Date) async -> [MeetingEvent]? {
        windows.append((from, to))
        running += 1
        mostAtOnce = max(mostAtOnce, running)
        try? await Task.sleep(for: takes)   // a second read could start here, if one were ever asked for
        running -= 1
        return events
    }
}

/// One at a time: a calendar change is announced to the whole process.
@MainActor @Suite(.serialized) struct AmbientTests {
    private let calendar = FakeCalendar()
    private let settings = SettingsStore(file: nil)

    init() {
        _ = AmbientSandbox.home
        settings.update {
            $0.meetings = false; $0.cameraCheck = false; $0.music = false
            $0.water = false; $0.bed = false; $0.health = false
        }
    }

    private func ambient() -> Ambient {
        Ambient(island: Island(), settings: settings, memoryFile: nil) { [calendar] in await calendar.read(from: $0, to: $1) }
    }

    private func until(_ timeout: Duration = .seconds(20), _ condition: () async -> Bool) async {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func withEverythingOffNothingIsReadAndNoTimerIsSet() async {
        let ambient = ambient()
        #expect(ambient.nextWake == nil)
        ambient.start()
        defer { ambient.stop() }
        #expect(ambient.nextWake == nil, "nothing is pending, so nothing will wake the app")
        #expect(ambient.track == nil)
        #expect(ambient.focusEndsAt == nil)
        #expect(ambient.focusPhase == .off)
        #expect([.idle, .away].contains(ambient.mood), "whoever runs this may have stepped away")
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await calendar.windows.isEmpty, "meetings are off: the calendar is never asked")
    }

    @Test func theFocusTimerIsOneWakeUpAtItsEnd() throws {
        let ambient = ambient()
        ambient.start()
        defer { ambient.stop() }
        ambient.focus(true)
        let ends = try #require(ambient.focusEndsAt)
        #expect(abs(ends.timeIntervalSinceNow - AmbientEngine.focusWork) < 5)
        #expect(ambient.nextWake == ends)
        #expect(ambient.focusPhase == .work(until: ends))
        #expect([.focus, .away].contains(ambient.mood))

        ambient.focus(false)
        #expect(ambient.focusPhase == .off)
        #expect(ambient.focusEndsAt == nil)
        #expect(ambient.nextWake == nil)
    }

    @Test func aSwitchTakesEffectAtOnce() throws {
        let ambient = ambient()
        ambient.start()
        defer { ambient.stop() }
        settings.update { $0.water = true }
        let wake = try #require(ambient.nextWake)
        #expect(abs(wake.timeIntervalSinceNow - 45 * 60) < 5, "one wake-up, three quarters of an hour away")
        settings.update { $0.water = false }
        #expect(ambient.nextWake == nil)
    }

    @Test func meetingsComeFromTheCalendarAndSetAWakeUpFiveMinutesAhead() async throws {
        let start = Date().addingTimeInterval(3 * 3600)
        await calendar.set(events: [MeetingEvent(id: "E1", title: "Standup", start: start, link: "https://zoom.us/j/1")])
        settings.update { $0.meetings = true }
        let ambient = ambient()
        let began = Date()
        ambient.start()
        defer { ambient.stop() }
        await until { ambient.nextWake == start - 5 * 60 }
        #expect(ambient.nextWake == start - 5 * 60)

        let windows = await calendar.windows
        #expect(windows.count == 1)
        let window = try #require(windows.first)
        #expect(abs(window.from.timeIntervalSince(began) + 10 * 60) < 5, "from ten minutes ago")
        #expect(abs(window.to.timeIntervalSince(began) - 24 * 3600) < 5, "a day ahead")

        settings.update { $0.meetings = false }
        #expect(ambient.nextWake == nil, "switched off: its timer goes with it")
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        try? await Task.sleep(for: .milliseconds(100))
        #expect(await calendar.windows.count == 1, "and the calendar is not asked again")
    }

    /// Access was taken away in System Settings: a meeting from memory may have been moved or called off since.
    @Test func aCalendarThatCanNoLongerBeReadHasNoMeetings() async {
        let start = Date().addingTimeInterval(3 * 3600)
        await calendar.set(events: [MeetingEvent(id: "E1", title: "Standup", start: start)])
        settings.update { $0.meetings = true }
        let ambient = ambient()
        ambient.start()
        defer { ambient.stop() }
        await until { ambient.nextWake == start - 5 * 60 }
        await calendar.set(events: nil)
        ambient.refreshMeetings()
        await until { ambient.nextWake != start - 5 * 60 }
        #expect(ambient.nextWake != start - 5 * 60, "nobody will be reminded of it")
    }

    @Test func theOneTimerFiresAtTheMomentAndIsSetForTheNext() async {
        // A meeting a little over five minutes away: its reminder is due in a second and a half.
        let start = Date().addingTimeInterval(5 * 60 + 1.5)
        await calendar.set(events: [MeetingEvent(id: "E1", title: "Standup", start: start)])
        settings.update { $0.meetings = true }
        let ambient = ambient()
        ambient.start()
        defer { ambient.stop() }
        await until { ambient.nextWake == start - 5 * 60 }
        #expect(ambient.nextWake == start - 5 * 60, "first: the reminder")

        await until { ambient.nextWake == start + 10 * 60 }
        #expect(ambient.nextWake == start + 10 * 60, "the reminder was given; next: taking the tile away")
        #expect(Date() >= start - 5 * 60, "and not before its time")
    }

    @Test func aBurstOfCalendarChangesIsOneMoreReadAndNeverTwoAtOnce() async {
        await calendar.set(takes: .milliseconds(2600))   // still reading when the changes have settled
        settings.update { $0.meetings = true }
        let ambient = ambient()
        ambient.start()
        defer { ambient.stop() }
        for _ in 1...6 { NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil) }
        await until { await calendar.windows.count >= 2 }
        #expect(await calendar.windows.count == 2)
        #expect(await calendar.mostAtOnce == 1)
        try? await Task.sleep(for: .milliseconds(300))
        #expect(await calendar.windows.count == 2, "six changes, one read")
    }

    @Test func afterStopNothingIsPendingAndNothingIsRead() async {
        settings.update { $0.meetings = true; $0.water = true }
        let ambient = ambient()
        ambient.start()
        await until { await calendar.windows.count == 1 }
        ambient.stop()
        NotificationCenter.default.post(name: .EKEventStoreChanged, object: nil)
        settings.update { $0.water = false }
        try? await Task.sleep(for: .milliseconds(150))
        #expect(await calendar.windows.count == 1)
    }

    @Test func withEverySwitchOnItStartsAndStopsCleanly() async {
        settings.update {
            $0.meetings = true; $0.cameraCheck = true; $0.music = true
            $0.water = true; $0.bed = true; $0.health = true
        }
        let ambient = ambient()
        ambient.start()
        ambient.start()   // twice is once
        #expect(ambient.nextWake != nil)
        await until { await calendar.windows.count == 1 }
        #expect(await calendar.windows.count == 1)
        _ = ambient.mood
        settings.update { $0.health = false; $0.music = false }
        settings.update { $0.health = true; $0.music = true }
        ambient.stop()
    }

    @Test func outsideTheAppBundleItSaysSoInsteadOfAsking() async {
        let ambient = ambient()
        ambient.start()
        defer { ambient.stop() }
        #expect(!ambient.canControlMusic)
        #expect(await ambient.music(.pause) == nil, "nothing was sent")
        #expect(ambient.calendarAccess == CalendarProbe.access)
        #expect(ambient.calendarAccess != .notDetermined)
    }
}
