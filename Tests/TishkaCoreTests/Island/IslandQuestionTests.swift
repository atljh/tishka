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

        rig.to(16)
        #expect(rig.snapshot.question?.session == "api", "its card is up for the one behind it too")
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
        #expect(rig.snapshot.summary == "1 working · 1 needs you")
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
        #expect(rig.snapshot.summary == "All quiet")
        rig.to(60)
        #expect(rig.take() == [], "no reminders either")

        rig.act { $0.showSessions = true }
        #expect(rig.snapshot.question == nil, "nobody followed it meanwhile: it may have been answered long ago")
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.take() == [])
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.status) == ["Idle"])
    }

    @Test func aGenericNotificationNeverReplacesTheQuestion() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: running swift test"))
        rig.to(13)
        rig.take()
        rig.post(.session("api", .needsYou))
        #expect(rig.snapshot.question == nil, "nothing new: no card")
        #expect(rig.take() == [], "and no chime")
        #expect(rig.snapshot.waitingCount == 1)
        rig.to(31)
        #expect(rig.snapshot.question?.text == "needs your OK: running swift test", "it still asks what it asked")
    }

    @Test func wordsForAQuestionThatCameWithoutThemAreNoSecondQuestion() {
        let rig = IslandRig()
        rig.watch = { $0.question?.text ?? "-" }
        rig.post(.session("api", .needsYou))
        rig.to(5)
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        #expect(rig.take() == [.chime(.needsYou)], "it chimed when it began to wait")
        rig.to(35)
        #expect(rig.diary == ["0.0 -", "0.0 Waiting for you", "5.0 needs your OK: git push", "17.0 -", "30.0 needs your OK: git push"],
                "its card is up long enough to be read, and the reminders are where they were")
    }

    @Test func theNextQuestionOfASessionIsANewOneHoweverShort() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: running swift test --filter IslandTests"))
        rig.to(100)
        rig.handle(.openTile("api"))
        rig.take()
        rig.post(.session("api", .needsYou, "needs your OK: ls"))
        #expect(rig.snapshot.question?.text == "needs your OK: ls")
        #expect(rig.take() == [.chime(.needsYou)], "the user has seen the one before it, not this one")
        rig.to(131)
        #expect(rig.take() == [.chime(.needsYou)], "with reminders of its own")
    }

    @Test func aSessionThatAsksSomethingElseKeepsItsPlace() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        rig.to(5)
        rig.post(.session("web", .needsYou, "needs your OK: npm install"))
        rig.to(10)
        rig.post(.session("api", .needsYou, "needs your OK: git tag v2"))
        #expect(rig.snapshot.question?.text == "needs your OK: git tag v2", "it has waited longer than web all the same")
    }

    @Test func aQuestionTheUserHasOpenedMakesWayForTheNext() {
        let rig = IslandRig()
        rig.watch = { $0.question?.text ?? "-" }
        rig.post(.session("api", .needsYou, "git push?"))
        rig.to(2)
        rig.handle(.openQuestion)
        rig.to(40)
        rig.take()
        rig.post(.session("web", .needsYou, "npm install?"))
        rig.to(53)
        #expect(rig.snapshot.line == StatusLine(kind: .lasting, icon: .exclamation, tint: .attention, text: "Needs you · web", meta: "+1"))
        rig.rest()
        #expect(rig.diary == ["0.0 -", "0.0 git push?", "2.0 -", "40.0 npm install?", "52.0 -", "70.0 npm install?", "76.0 -",
                              "100.0 npm install?", "106.0 -", "130.0 npm install?", "136.0 -"])
        #expect(rig.take() == Array(repeating: .chime(.needsYou), count: 4), "web asked and reminded three times; api, where the user has been, not again")
        #expect(rig.snapshot.line?.text == "Needs you · web", "the one nobody has been to")

        rig.post(.session("web", .working, "running npm install"))
        #expect(rig.snapshot.line?.text == "Needs you · api", "it still waits")
        #expect(rig.snapshot.question == nil)
        #expect(rig.take() == [])
    }

    @Test func everyQuestionHasACardAndRemindersOfItsOwn() {
        let rig = IslandRig()
        rig.watch = { $0.question?.session ?? "-" }
        rig.post(.session("api", .needsYou, "git push?"))
        rig.to(40)
        rig.post(.session("web", .needsYou, "npm install?"))   // api still has reminders to come
        rig.to(300)
        rig.post(.session("cli", .needsYou, "ls?"))   // the others have had theirs
        rig.rest()
        #expect(rig.diary == ["0.0 -", "0.0 api", "12.0 -", "30.0 api", "36.0 -", "40.0 api", "52.0 -", "60.0 api", "66.0 -", "90.0 api",
                              "96.0 web", "108.0 -", "126.0 web", "132.0 -", "156.0 web", "162.0 -", "186.0 web", "192.0 -",
                              "300.0 cli", "312.0 -", "330.0 cli", "336.0 -", "360.0 cli", "366.0 -", "390.0 cli", "396.0 -"])
        #expect(rig.take() == Array(repeating: .chime(.needsYou), count: 12))
        #expect(rig.snapshot.waitingCount == 3)
        #expect(rig.snapshot.line?.text == "Needs you · api", "all said: whoever has waited longest")
    }

    @Test func aQuestionOpenedBehindAnotherIsNotPutUpLater() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        rig.post(.session("web", .needsYou, "needs your OK: npm install"))
        rig.handle(.openTile("web"))
        rig.take()
        rig.post(.session("api", .working, "running git push"))
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.line?.text == "Needs you · web", "it still waits")
        rig.rest()
        #expect(rig.take() == [])
    }

    @Test func aQuestionHasThreeRemindersHoweverOftenAnotherComesBeforeIt() {
        let rig = IslandRig()
        rig.watch = { $0.question?.session ?? "-" }
        func askAndAnswer(_ id: String, at seconds: TimeInterval) {
            rig.to(seconds)
            rig.post(.hands(.needsYou, "Send it?", confirm: ConfirmRequest(id: id, deadline: rig.now.addingTimeInterval(120))))
            rig.to(seconds + 25)
            rig.handle(.answer(true))
            rig.post(.hands(.working, "sending"))
        }
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        askAndAnswer("c1", at: 40)   // over the reminder due at 60
        askAndAnswer("c2", at: 150)
        rig.to(400)
        #expect(rig.diary == ["0.0 -", "0.0 api", "12.0 -", "30.0 api", "36.0 -", "40.0 hands", "65.0 api", "71.0 -", "95.0 api", "101.0 -",
                              "150.0 hands", "175.0 -"])
        #expect(rig.take().filter { $0 == .chime(.needsYou) }.count == 6, "api asked and reminded three times; hands asked twice")
    }

    @Test func workBesideAQuestionDoesNotAnswerItButMovingOnDoes() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        rig.post(.session("api", .working, "subagent: reading docs", keepsWaiting: true))
        #expect(rig.snapshot.waitingCount == 1)
        #expect(rig.island.sessions.summary == "1 needs you")

        rig.post(IslandEvent(session: "api"))
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.summary == "1 working")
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
        rig.to(20)   // its card has folded
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.dismissible) == [false])
        rig.handle(.dismissTile("api"))
        #expect(rig.snapshot.waitingCount == 1, "putting it away would not answer it")

        rig.handle(.hover(false))
        rig.to(1801)
        rig.handle(.hover(true))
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
