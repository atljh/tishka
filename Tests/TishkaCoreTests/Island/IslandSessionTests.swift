import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Sessions".
@Suite @MainActor
struct IslandSessionTests {
    /// The projects of every coding session the island still knows.
    private func known(_ rig: IslandRig) -> [String] {
        rig.island.recentActivity(within: 1e9, limit: 100).compactMap(\.project).sorted()
    }

    @Test func sessionsLeaveByThemselves() {
        let rig = IslandRig()
        rig.post(.session("busy", .working, "editing main.swift"))
        rig.post(.session("news", .done))
        rig.post(.session("seen", .done))
        rig.handle(.openTile("seen"))
        #expect(rig.take() == [.chime(.done), .chime(.done), .focusSession("seen", app: nil)])

        rig.to(599)
        #expect(known(rig) == ["busy", "news", "seen"])
        rig.to(601)
        #expect(known(rig) == ["busy", "news"], "finished and seen: ten minutes")
        rig.to(1799)
        #expect(known(rig) == ["busy", "news"])
        rig.to(1801)
        #expect(known(rig) == ["news"], "silent for half an hour")
        rig.to(86_399)
        #expect(known(rig) == ["news"])
        rig.to(86_401)
        #expect(known(rig) == [], "finished and never looked at: a day")

        rig.rest()
        #expect(rig.snapshot.dots.isEmpty)
        #expect(rig.snapshot.mood == .sleep)
        #expect(rig.snapshot.line?.text == "zzz")
    }

    @Test func whoeverFallsSilentAtWorkIsNotAtWorkForTheRestOfTheDay() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        // News in the middle of a turn, or a hook that came in after the end: at work, and not yet seen.
        rig.post(.session("api", .working, "running swift test", newTurn: true))
        rig.post(.session("api", .failed, "tests failed", badge: .set(Badge(kind: .tests, text: "Tests failed"))))
        rig.post(.session("web", .done))
        rig.post(.session("web", .working, "editing main.swift"))
        rig.to(1799)
        #expect(rig.island.anySessionWorking)
        #expect(rig.snapshot.mood == .working)

        rig.to(1801)   // killed, or the Mac went down: their last word never came
        #expect(!rig.island.anySessionWorking, "nothing to keep the Mac awake for")
        #expect(rig.snapshot.mood == .sleep)
        #expect(rig.snapshot.dots.isEmpty)
        #expect(rig.snapshot.summary == "All quiet")
        #expect(rig.snapshot.tiles.map(\.status) == ["Tests failed", "Idle · not seen"], "what they have to show for themselves stays")
        rig.to(86_399)
        #expect(known(rig) == ["api", "web"])
        rig.to(86_401)
        #expect(known(rig) == [], "for a day")
    }

    /// What the pointer is on its way to must not step aside for the next tool of another session.
    @Test func thoseAtWorkKeepTheirPlaces() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        for id in ["api", "web", "docs"] { rig.post(.session(id, .working, newTurn: true)); rig.pass(1) }
        #expect(rig.snapshot.tiles.map(\.id) == ["docs", "web", "api"] && rig.snapshot.dots.map(\.id) == ["docs", "web", "api"], "the newest turn first")
        rig.post(.session("api", .working, "running npm test"))
        #expect(rig.snapshot.tiles.map(\.id) == ["docs", "web", "api"], "the rows")
        #expect(rig.snapshot.dots.map(\.id) == ["docs", "web", "api"], "and the dots at the notch")
        rig.post(.session("api", .working, newTurn: true))
        #expect(rig.snapshot.tiles.map(\.id) == ["api", "docs", "web"])
    }

    /// A build that takes more than half an hour, or a Mac that slept: silence is nothing the session said.
    @Test func aTurnThatGoesOnAfterALongSilenceIsStillTheSameTurn() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("api", .working, "running swift test", newTurn: true))
        rig.to(300)
        rig.post(.session("api", .failed, "tests failed", badge: .set(Badge(kind: .tests, text: "Tests failed"))))
        rig.to(310)
        rig.post(.session("api", .working, "running make all"))
        rig.to(2410)
        #expect(!rig.island.anySessionWorking)
        #expect(rig.island.recentActivity(within: 3600).map(\.state) == ["idle"])
        rig.post(.session("api", .working, "running swift test", badge: .clearFailures))
        rig.to(2470)
        #expect(rig.snapshot.tiles.map(\.status) == ["Working · 41m"], "counted from the prompt")
    }

    @Test func aToolThatFailsAfterALongSilenceShowsTheTurnIsStillOn() {
        let rig = IslandRig()
        rig.post(.session("api", .working, "running gh pr create", newTurn: true,
                          badge: .set(Badge(kind: .pr, text: "PR #7 ready", url: "https://github.com/acme/api/pull/7"))))
        rig.to(2100)
        #expect(!rig.island.anySessionWorking)
        rig.post(.session("api", .failed, "make all failed"))
        #expect(rig.island.anySessionWorking)
        #expect(rig.snapshot.mood == .working)
        #expect(rig.snapshot.summary == "1 working")
        #expect(rig.snapshot.dots.map(\.state) == [.working])
        #expect(rig.island.recentActivity().map(\.state) == ["working"])
    }

    @Test func atMostSixteenSessionsAndTheOldestThatIsNotWaitingGoesFirst() {
        let rig = IslandRig()
        rig.post(.session("s01", .needsYou, "needs your OK"))
        for index in 2...16 { rig.post(.session(String(format: "s%02d", index), .working)) }
        #expect(known(rig).count == 16)

        rig.post(.session("s17", .working))
        #expect(known(rig).count == 16)
        #expect(known(rig).first == "s01", "the one that waits is kept")
        #expect(!known(rig).contains("s02"))
        #expect(known(rig).last == "s17")
    }

    @Test func aFailedToolMidTurnDoesNotChime() {
        let rig = IslandRig()
        rig.watch = { "\($0.mood)" }
        rig.post(.session("api", .working, "running swift test"))
        rig.post(.session("api", .failed, "swift test failed"))
        rig.to(10)
        #expect(rig.take() == [])
        #expect(rig.diary == ["0.0 idle", "0.0 working"], "no failed mood either")
        #expect(rig.snapshot.dots.map(\.state) == [.working], "the session is still working")
        #expect(rig.snapshot.line == nil)

        rig.post(.session("api", .failed, "the API returned 500", turnEnded: true))
        #expect(rig.take() == [.chime(.failed)])
        #expect(rig.snapshot.mood == .failed)
        #expect(rig.snapshot.dots.map(\.state) == [.failed])
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .xmark, tint: .failed, text: "api · Stopped"))

        rig.to(20)
        rig.post(.session("api", .failed, "a hook that came late"))
        #expect(rig.take() == [])
        #expect(rig.snapshot.dots.map(\.state) == [.failed], "a turn that is over stays over")
    }

    @Test func aDismissedSessionIsBackWithItsNextWordAndKeepsItsTitle() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("api", .working, "editing", title: "Fix login", badge: .set(Badge(kind: .tests, text: "Tests failed"))))
        rig.handle(.dismissTile("api"))
        #expect(rig.snapshot.tiles.isEmpty)
        #expect(rig.snapshot.dots.isEmpty)
        #expect(!rig.island.anySessionWorking)

        rig.post(IslandEvent(session: "api"))
        #expect(rig.snapshot.tiles.isEmpty, "a late hook with nothing to say brings nothing back")
        rig.post(.session("api", .working, "running tests", title: "Another prompt"))
        #expect(rig.snapshot.tiles.map(\.title) == ["Fix login"], "the first title wins")
        #expect(rig.snapshot.tiles.map(\.kind) == [.working], "what was put away with it stays away")
        #expect(rig.snapshot.tiles.map(\.subtitle) == ["api"])
    }

    @Test func aTurnNobodyAnnouncedStillStartsTheClock() {
        let rig = IslandRig()
        rig.post(IslandEvent(session: SessionID.agent("codex", key: "1f"), mood: .working, agent: "Codex", project: "api"))
        rig.to(100)
        rig.post(IslandEvent(session: SessionID.agent("codex", key: "1f"), mood: .done))
        rig.to(400)
        rig.post(IslandEvent(session: SessionID.agent("codex", key: "1f"), mood: .working))
        rig.to(440)
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.status) == ["Working · 1m"], "counted from when it went back to work, not from its first event")
        #expect(rig.snapshot.tiles.map(\.title) == ["Codex"])
        #expect(rig.snapshot.tiles.map(\.subtitle) == ["api"])
    }

    @Test func aSessionThatEndedStaysUntilItHasBeenSeen() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("api", .working))
        rig.post(IslandEvent(session: "api", sessionEnded: true))
        #expect(rig.snapshot.tiles.isEmpty, "nothing to show for itself: gone at once")

        rig.post(.session("web", .done))
        rig.post(IslandEvent(session: "web", sessionEnded: true))
        #expect(rig.snapshot.tiles.map(\.status) == ["Done · not seen"])
        rig.handle(.openTile("web"))
        #expect(rig.snapshot.tiles.isEmpty)
        #expect(known(rig).isEmpty)
    }

    @Test func aSessionThatEndsAtWorkIsNotAtWorkAnyMore() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("api", .working, badge: .set(Badge(kind: .tests, text: "Tests failed"))))
        rig.post(IslandEvent(session: "api", sessionEnded: true))
        #expect(rig.snapshot.tiles.map(\.status) == ["Tests failed"])
        #expect(rig.snapshot.dots.isEmpty)
        #expect(!rig.island.anySessionWorking)
    }

    @Test func aSessionResumedAfterItsEndIsAliveAgain() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("api", .done))
        rig.post(IslandEvent(session: "api", sessionEnded: true))
        rig.post(.session("api", .working, "editing main.swift"))
        rig.handle(.openTile("api"))
        #expect(rig.snapshot.tiles.map(\.status) == ["Working"], "a look at it takes only the ended away")
    }

    @Test func whatTheUserHasAnsweredStoppedOrOpenedIsNoLongerNews() {
        let looks: [(IslandRig) -> Void] = [
            { $0.post(.session("api", .listening, newTurn: true)) },
            { $0.post(IslandEvent(session: "api", interrupted: true)) },
            { $0.post(.session("api", .needsYou, "needs your OK")); $0.handle(.openQuestion) },
        ]
        for look in looks {
            let rig = IslandRig()
            rig.handle(.hover(true))
            rig.post(.session("api", .done))
            #expect(rig.snapshot.tiles.map(\.status) == ["Done · not seen"])
            look(rig)
            rig.post(.session("api", .idle))
            #expect(rig.snapshot.tiles.map(\.status) == ["Idle"])
        }
    }

    @Test func anInterruptedTurnIsAtRestWithNothingToReport() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("api", .working, "editing"))
        rig.post(IslandEvent(session: "api", interrupted: true))
        #expect(rig.take() == [])
        #expect(rig.snapshot.dots.isEmpty)
        #expect(rig.snapshot.tiles == [Tile(id: "api", kind: .idle, mark: .dot(hue: 335), tint: .neutral, title: "api", status: "Idle")])
    }

    @Test func aSessionSaidToBeIdleKeepsWhatItFinishedWith() {
        let rig = IslandRig()
        rig.post(.session("api", .done))
        rig.post(.session("web", .working))
        rig.post(.session("api", .idle))
        rig.post(.session("web", .idle))
        #expect(rig.snapshot.dots == [SessionDot(id: "api", hue: 335, state: .done)], "done and not yet seen is still news")
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.status) == ["Idle", "Done · not seen"])
    }

    @Test func switchedOffCodingSessionsAreNowhereAndTheirEventsAreIgnored() {
        let rig = IslandRig()
        rig.post(.session("api", .working, "editing main.swift"))
        rig.post(.session("web", .done))
        rig.post(.hands(.working, "on it"))
        rig.handle(.hover(true))
        rig.act { $0.showSessions = false }
        #expect(rig.snapshot.tiles.map(\.id) == ["hands"])
        #expect(rig.snapshot.dots.isEmpty)
        #expect(rig.snapshot.summary == "1 working")
        #expect(!rig.island.anySessionWorking)
        #expect(rig.island.recentActivity().isEmpty)

        rig.take()
        rig.post(.session("api", .done))
        rig.post(.session("new", .needsYou, "needs your OK"))
        #expect(rig.take() == [], "no chime for what is switched off")
        #expect(rig.snapshot.question == nil)
        rig.to(10)
        #expect(rig.snapshot.line == nil)
        rig.post(.nudge("Drink some water", icon: .glass))
        #expect(rig.snapshot.line?.text == "Drink some water", "the Mac's own nudges still show")

        rig.act { $0.showSessions = true }
        #expect(rig.snapshot.tiles.map(\.id) == ["hands", "web", "api"])
        #expect(rig.snapshot.tiles.map(\.status) == ["Working", "Done · not seen", "Idle"],
                "what is finished stays so; of the one at work nobody knows, least of all that it is still at it")
        #expect(!rig.island.anySessionWorking)
        #expect(rig.snapshot.question == nil)
    }

    @Test func aSessionCannotTakeTheIdOfACard() {
        let rig = IslandRig()
        let cards = [Card(id: "music", kind: .music, title: "Midnight City"),
                     Card(id: "focus", kind: .focus, title: "Focus", at: IslandRig.start.addingTimeInterval(1500)),
                     Card(id: "meeting:1@2", kind: .meeting, title: "Standup", at: IslandRig.start.addingTimeInterval(1500))]
        rig.handle(.hover(true))
        for card in cards {
            rig.act { $0.setCard(card) }
            rig.post(.session(card.id, .needsYou, "needs your OK"))
        }
        #expect(rig.snapshot.tiles.map(\.kind) == [.meeting, .music, .focus])
        #expect(rig.take() == [])
        rig.handle(.openTile("music"))
        #expect(rig.take() == [.toggleMusic], "the song's row is still the song's")
    }

    @Test func eventsFromNobodyOrFromNonsenseLeaveNoRecord() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(IslandEvent(session: String(repeating: "x", count: 257), mood: .working, project: "api"))
        rig.post(IslandEvent(session: "", mood: .working, project: "api"))
        rig.post(IslandEvent(session: SessionID.ambient, mood: .working, project: "api"))
        rig.post(IslandEvent(mood: .working, project: "api"))
        rig.post(IslandEvent(session: "late", project: "api"))
        #expect(known(rig).isEmpty)
        #expect(rig.snapshot.tiles.isEmpty)
        #expect(rig.snapshot.mood == .idle)
    }

    @Test func handsLastTaskIsNamedByTheAppItEndedIn() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.hands(.working, "on it"))
        #expect(rig.snapshot.tiles == [Tile(id: "hands", kind: .working, mark: .icon(.cursor), tint: .working, title: "On your Mac",
                                             status: "Working", activity: "on it")])
        #expect(!rig.island.anySessionWorking, "his own hands are not a coding session")

        rig.post(.hands(.done, "Message sent", meta: "6 steps", app: "Mail", turnEnded: true))
        #expect(rig.snapshot.tiles == [Tile(id: "hands", kind: .task, mark: .icon(.cursor), tint: .accent, title: "Mail",
                                             status: "Message sent")])
        #expect(rig.snapshot.dots.isEmpty, "the dots are for coding sessions")
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .check, tint: .done, text: "Message sent", meta: "6 steps"))
        #expect(rig.take() == [.chime(.done)])
        #expect(rig.snapshot.summary == "All quiet", "his own task is not news waiting to be looked at")

        rig.handle(.openTile("hands"))
        #expect(rig.take() == [.focusApp("Mail")])
        rig.post(.hands(.working, "on it"))
        #expect(rig.snapshot.tiles.first?.title == "On your Mac", "the next task is not in Mail")
    }

    @Test func whatHandsDoAtOnceDoesNotWearTheAppOfTheTaskBefore() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.hands(.done, "Message sent", app: "Mail", turnEnded: true))
        rig.to(60)
        rig.post(.hands(.done, "Quit Safari."))
        rig.take()
        #expect(rig.snapshot.tiles == [Tile(id: "hands", kind: .task, mark: .icon(.cursor), tint: .accent, title: "On your Mac", status: "Quit Safari.")])
        rig.handle(.openTile("hands"))
        #expect(rig.take() == [], "and brings no app forward")
    }

    @Test func recentActivityListsCodingSessionsMostRecentFirst() {
        let rig = IslandRig()
        rig.post(IslandEvent(session: "a", mood: .working, text: "editing Island.swift", agent: "Codex", project: "api"))
        rig.to(10)
        rig.post(.session("web", .done, "all green"))
        rig.post(.hands(.working, "on it"))
        rig.to(20)
        #expect(rig.island.recentActivity() == [
            SessionActivity(agent: "Claude Code", project: "web", state: "done", activity: "all green", at: IslandRig.start.addingTimeInterval(10)),
            SessionActivity(agent: "Codex", project: "api", state: "working", activity: "editing Island.swift", at: IslandRig.start),
        ])
        #expect(rig.island.recentActivity(limit: 1).map(\.project) == ["web"])
        #expect(rig.island.recentActivity(within: 15).map(\.project) == ["web"])
        #expect(rig.island.recentActivity(limit: 0).isEmpty)

        #expect(rig.island.anySessionWorking)
        rig.post(IslandEvent(session: "a", mood: .done))
        #expect(!rig.island.anySessionWorking)
    }

    @Test func whatComesFromOutsideIsCutToSize() {
        let rig = IslandRig()
        let long = String(repeating: "word ", count: 200)
        rig.handle(.hover(true))
        rig.post(IslandEvent(session: "s", mood: .needsYou, text: long, agent: long, project: long, title: long))
        #expect(rig.snapshot.question?.text.count == 240)
        #expect(rig.snapshot.question?.title.count == 60)
        #expect(rig.snapshot.tiles.first?.title.count == 60)
        #expect(rig.snapshot.tiles.first?.activity?.count == 80)
        rig.post(.nudge(long))
        rig.post(IslandEvent(session: "s", mood: .done))
        #expect(rig.snapshot.line?.text.count == 80)
        #expect(rig.snapshot.line?.text.hasSuffix("…") == true)

        rig.act { $0.setWork(WorkStatus(doing: long, task: long, step: -3)) }
        #expect(rig.snapshot.work?.doing.count == 80)
        #expect(rig.snapshot.work?.task.count == 80)
        #expect(rig.snapshot.work?.step == 0)
    }
}
