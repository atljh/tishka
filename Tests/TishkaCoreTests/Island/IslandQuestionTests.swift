import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Questions".
@Suite @MainActor
struct IslandQuestionTests {
    static let openOrFolded: (IslandSnapshot) -> String = { $0.question == nil ? "folded" : "open" }

    @Test func aQuestionOpensTheCardFoldsAndRemindsThreeTimes() {
        let rig = IslandRig()
        rig.watch = Self.openOrFolded
        rig.post(.session("api", .needsYou, "needs your OK: running swift test"))

        #expect(rig.snapshot.question == Question(session: "api", title: "api", text: "needs your OK: running swift test", kind: .open))
        #expect(rig.snapshot.mood == .needsYou)
        #expect(rig.snapshot.waitingCount == 1)
        #expect(rig.snapshot.line == nil)
        #expect(rig.take() == [.chime(.needsYou)])

        rig.to(29)
        #expect(rig.take() == [])
        #expect(rig.snapshot.line == StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: "Needs you · api"))
        #expect(rig.snapshot.mood == .needsYou)

        rig.rest()
        #expect(rig.diary == ["0.0 folded", "0.0 open", "12.0 folded", "30.0 open", "36.0 folded",
                              "60.0 open", "66.0 folded", "90.0 open", "96.0 folded"])
        #expect(rig.take() == [.chime(.needsYou), .chime(.needsYou), .chime(.needsYou)])
        #expect(rig.snapshot.waitingCount == 1)
        #expect(rig.snapshot.mood == .needsYou)
    }

    @Test func theNextQuestionSurfacesWhenTheFirstIsAnswered() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        rig.to(5)
        rig.post(.session("web", .needsYou, "needs your OK: npm install"))
        #expect(rig.snapshot.question?.session == "api")
        #expect(rig.snapshot.waitingCount == 2)
        #expect(rig.take() == [.chime(.needsYou), .chime(.needsYou)])

        rig.to(18)
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.line?.text == "Needs you · api")
        #expect(rig.snapshot.line?.meta == "+1")
        #expect(rig.snapshot.summary == "2 need you")

        rig.to(20)
        rig.post(.session("api", .working, "running git push"))
        #expect(rig.snapshot.question == Question(session: "web", title: "web", text: "needs your OK: npm install", kind: .open))
        #expect(rig.snapshot.waitingCount == 1)
        #expect(rig.snapshot.mood == .needsYou)
        #expect(rig.take() == [])

        rig.to(33)
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.line?.text == "Needs you · web")
        #expect(rig.snapshot.line?.meta == nil)
        #expect(rig.snapshot.dots.map(\.state) == [.waiting, .working])
    }

    @Test func aQuestionTakenBackInTheSameBreathIsNeverAsked() {
        let rig = IslandRig()
        rig.post(IslandEvent(session: "api", mood: .needsYou, text: "needs your OK", project: "api", interrupted: true))
        rig.post(IslandEvent(session: "web", mood: .needsYou, text: "needs your OK", project: "web", sessionEnded: true))
        #expect(rig.take() == [], "no chime for a question nobody can answer")
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.snapshot.mood == .idle)
    }

    @Test func onlyTheTileOfTheQuestionOnShowFoldsItsCard() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        rig.post(.session("web", .needsYou, "needs your OK: npm install"))
        rig.take()
        rig.handle(.hover(true))
        rig.handle(.openTile("web"))
        #expect(rig.snapshot.question?.session == "api", "web's tile leaves api's card alone")
        rig.handle(.openTile("api"))
        #expect(rig.snapshot.question == nil, "its own tile folds it: the user has gone to answer")
        #expect(rig.take() == [.focusSession("web", app: nil), .focusSession("api", app: nil)])
        rig.handle(.hover(false))
        rig.rest()
        #expect(rig.take() == [], "and is not reminded of what they have seen")
    }

    @Test func openBringsTheSessionForwardAndFoldsTheCard() {
        let rig = IslandRig()
        rig.post(IslandEvent(session: "api", mood: .needsYou, text: "needs your OK: rm -rf build", project: "api", app: "com.apple.Terminal"))
        rig.take()
        rig.handle(.openQuestion)
        #expect(rig.take() == [.focusSession("api", app: "com.apple.Terminal")])
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.waitingCount == 1, "opening it is not answering it")
        rig.rest()
        #expect(rig.take() == [], "no reminders once you have been there")
    }

    @Test func theCardStaysOpenWhileThePointerIsOnTheIsland() {
        let rig = IslandRig()
        rig.watch = Self.openOrFolded
        rig.post(.session("api", .needsYou, "needs your OK"))
        rig.to(5)
        rig.handle(.hover(true))
        rig.to(20)
        rig.handle(.hover(false))
        rig.to(25)
        #expect(rig.diary == ["0.0 folded", "0.0 open", "20.4 folded"])
    }

    @Test func sessionsSwitchedOffTakeTheirQuestionsAlong() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK"))
        rig.to(3)
        rig.take()
        rig.act { $0.showSessions = false }
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.snapshot.mood == .idle)
        #expect(rig.snapshot.dots.isEmpty)
        #expect(rig.snapshot.summary == "All quiet")
        rig.to(60)
        #expect(rig.take() == [], "no reminders either")

        rig.act { $0.showSessions = true }
        #expect(rig.snapshot.question?.session == "api")
        #expect(rig.take() == [], "back in sight, without the chime")
    }

    @Test func aVaguerQuestionNeverReplacesTheOneOnShow() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: running swift test"))
        rig.to(13)
        rig.take()
        rig.post(.session("api", .needsYou, "waiting for you"))
        #expect(rig.snapshot.question == nil, "nothing new: no card")
        #expect(rig.take() == [], "and no chime")

        rig.post(.session("api", .needsYou, "needs your OK: running swift test --filter IslandTests"))
        #expect(rig.snapshot.question?.text == "needs your OK: running swift test --filter IslandTests")
        #expect(rig.take() == [])
    }

    @Test func workBesideAQuestionDoesNotAnswerItButMovingOnDoes() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        rig.post(.session("api", .working, "subagent: reading docs", keepsWaiting: true))
        #expect(rig.snapshot.waitingCount == 1)
        #expect(rig.snapshot.dots.map(\.state) == [.waiting])

        rig.post(IslandEvent(session: "api"))
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.dots.map(\.state) == [.working])
    }

    @Test func aQuestionGoesWhenTheTurnIsInterruptedOrTheSessionEnds() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK"))
        rig.post(.session("web", .needsYou, "needs your OK"))
        rig.take()
        rig.post(IslandEvent(session: "api", interrupted: true))
        #expect(rig.snapshot.question?.session == "web")
        rig.post(IslandEvent(session: "web", sessionEnded: true))
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.take() == [], "neither is anything to chime about")
        #expect(rig.island.recentActivity().map(\.project) == ["api"])
        #expect(rig.island.recentActivity().first?.state == "idle")
    }

    @Test func aQuestionCanBePutAwayOnceItsSessionHasBeenSilentForHalfAnHour() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK"))
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.dismissible) == [false])
        rig.handle(.dismissTile("api"))
        #expect(rig.snapshot.waitingCount == 1, "putting it away would not answer it")

        rig.to(1801)
        #expect(rig.snapshot.tiles.map(\.dismissible) == [true])
        rig.handle(.dismissTile("api"))
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.snapshot.tiles.isEmpty)
    }

    @Test func aQuestionWithoutATileLapsesWithItsSession() {
        let rig = IslandRig()
        rig.post(IslandEvent(session: "s1", mood: .needsYou, agent: "Codex"))
        #expect(rig.snapshot.question == Question(session: "s1", title: "Codex", text: "Waiting for you", kind: .open))
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.isEmpty, "no project folder, no tile")
        rig.handle(.hover(false))
        rig.to(1799)
        #expect(rig.snapshot.waitingCount == 1)
        rig.to(1801)
        #expect(rig.snapshot.waitingCount == 0)
    }

    @Test func aQuestionFromNobodyKnownIsClaudeCodes() {
        let rig = IslandRig()
        rig.post(IslandEvent(session: "s2", mood: .needsYou, text: "   "))
        #expect(rig.snapshot.question == Question(session: "s2", title: "Claude Code", text: "Waiting for you", kind: .open))
    }
}
