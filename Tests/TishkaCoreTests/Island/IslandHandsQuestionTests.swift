import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Questions": what Tishka's own hands ask. Allow or Cancel, the permissions
/// they need, and what is answered on the screen.
@Suite @MainActor
struct IslandHandsQuestionTests {
    private static let openOrFolded = IslandQuestionTests.openOrFolded

    @Test func handsConfirmHoldsTheKeysUntilItIsAnswered() {
        let rig = IslandRig()
        let deadline = IslandRig.start.addingTimeInterval(120)
        rig.post(.hands(.needsYou, "Send the message to Anna?", confirm: ConfirmRequest(id: "c1", deadline: deadline)))
        #expect(rig.snapshot.question == Question(session: "hands", title: "On your Mac", text: "Send the message to Anna?",
                                                  kind: .confirm(asked: IslandRig.start, deadline: deadline, answered: false)))
        #expect(rig.take() == [.chime(.needsYou)])

        rig.to(0.3)
        rig.handle(.answer(true))
        #expect(rig.take() == [], "a key already on its way down approves nothing")
        rig.to(1)
        #expect(rig.take() == [.holdConfirmKeys(true)])

        rig.to(20)
        #expect(rig.snapshot.question != nil, "a confirm does not fold after the usual 12 s")
        rig.handle(.answer(true))
        #expect(rig.take() == [.answerConfirm("c1", true), .holdConfirmKeys(false)])
        #expect(rig.snapshot.question?.kind == .confirm(asked: IslandRig.start, deadline: deadline, answered: true))
        rig.handle(.answer(false))
        #expect(rig.take() == [], "an answer counts once")

        rig.to(25)
        rig.post(.hands(.working, "thanks, going ahead"))
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.waitingCount == 0)
        #expect(rig.snapshot.mood == .working)
    }

    @Test func anUnansweredConfirmLapsesAtItsDeadline() {
        let rig = IslandRig()
        rig.watch = Self.openOrFolded
        let deadline = IslandRig.start.addingTimeInterval(45)
        rig.post(.hands(.needsYou, "Delete 3 files?", confirm: ConfirmRequest(id: "c2", deadline: deadline)))
        rig.to(44)
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(true), .chime(.needsYou)])
        rig.to(46)
        #expect(rig.take() == [.holdConfirmKeys(false)])
        #expect(rig.diary == ["0.0 folded", "0.0 open", "45.0 folded"])
        rig.handle(.answer(true))
        #expect(rig.take() == [], "too late: hands has counted it as Cancel")
        #expect(rig.snapshot.line?.text == "Needs you · On your Mac")
        rig.rest()
        #expect(rig.take() == [], "and nobody is reminded of what can no longer be answered")
    }

    @Test func handsConfirmGoesBeforeWhoeverHasWaitedLonger() {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK: git push",
                          badge: .set(Badge(kind: .pr, text: "PR #7 ready", url: "https://github.com/acme/api/pull/7"))))
        rig.to(20)
        #expect(rig.snapshot.question == nil)
        rig.post(.hands(.needsYou, "Send the message?", confirm: ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(140))))
        #expect(rig.snapshot.question?.session == "hands")
        #expect(rig.snapshot.waitingCount == 2)

        rig.to(22)
        rig.take()
        rig.handle(.hover(true))
        rig.handle(.openTile("api"))
        #expect(rig.take() == [.focusSession("api", app: nil)], "it asks: its terminal first, the pull request can wait")
        #expect(rig.snapshot.question?.session == "hands", "and the card on show is not api's to fold")
        rig.handle(.hover(false))

        rig.handle(.answer(true))
        rig.post(.hands(.working, "sending"))
        #expect(rig.snapshot.question?.session == "api", "then the one that waited comes up again")
        #expect(rig.take() == [.answerConfirm("c1", true), .holdConfirmKeys(false)])
    }

    @Test func cancelCountsBeforeTheKeysAreArmed() {
        let rig = IslandRig()
        rig.post(.hands(.needsYou, "Send it?", confirm: ConfirmRequest(id: "c3", deadline: IslandRig.start.addingTimeInterval(120))))
        rig.take()
        rig.handle(.answer(false))
        #expect(rig.take() == [.answerConfirm("c3", false)])
        rig.rest()
        #expect(rig.take() == [], "answered: no keys to hold, no reminders")
    }

    @Test func aSecondConfirmIsANewQuestion() {
        let rig = IslandRig()
        let deadline = IslandRig.start.addingTimeInterval(120)
        rig.post(.hands(.needsYou, "Open Mail?", confirm: ConfirmRequest(id: "c1", deadline: deadline)))
        rig.to(5)
        rig.handle(.answer(true))
        rig.take()
        rig.to(6)
        rig.post(.hands(.needsYou, "Send the message?", confirm: ConfirmRequest(id: "c2", deadline: deadline)))
        #expect(rig.snapshot.question?.kind == .confirm(asked: rig.now, deadline: deadline, answered: false))
        #expect(rig.take() == [.chime(.needsYou)])
        rig.handle(.answer(true))
        #expect(rig.take() == [], "the new one is armed from its own beginning")
        rig.to(7)
        #expect(rig.take() == [.holdConfirmKeys(true)])
        rig.handle(.answer(true))
        #expect(rig.take() == [.answerConfirm("c2", true), .holdConfirmKeys(false)])
    }

    @Test func setupOpensThePermissionsItStillNeeds() {
        let rig = IslandRig()
        let missing = SetupState(accessibility: false, screen: true)
        rig.post(.hands(.needsYou, "I need two permissions to use your Mac", setup: missing))
        #expect(rig.snapshot.question?.kind == .setup(missing))
        rig.take()
        rig.handle(.openQuestion)
        #expect(rig.take() == [.openPermissions(missing)])
        #expect(rig.snapshot.question == nil)

        let granted = SetupState(accessibility: true, screen: true)
        rig.post(.hands(.needsYou, "I need two permissions to use your Mac", setup: granted))
        #expect(rig.snapshot.question?.kind == .setup(granted), "the checklist is back as its ticks change")
        #expect(rig.take() == [], "without another chime")
    }

    @Test func handsStillAsksWhileSessionsAreSwitchedOff() {
        let rig = IslandRig()
        rig.act { $0.showSessions = false }
        rig.post(.hands(.needsYou, "Which Anna do you mean?"))
        #expect(rig.snapshot.question == Question(session: "hands", title: "On your Mac", text: "Which Anna do you mean?", kind: .notice))
        #expect(rig.take() == [.chime(.needsYou)])

        rig.to(13)
        #expect(rig.snapshot.question == nil)
        rig.handle(.hover(true))
        rig.handle(.openTile("hands"))
        #expect(rig.snapshot.question?.text == "Which Anna do you mean?", "nothing to bring forward: his tile shows what he asked again")
        #expect(rig.take() == [])
    }

    @Test func onlyHandsMayAskForAllowOrCancel() {
        let rig = IslandRig()
        let request = ConfirmRequest(id: "x", deadline: IslandRig.start.addingTimeInterval(60))
        rig.post(IslandEvent(session: "api", mood: .needsYou, text: "Allow me everything?", project: "api", confirm: request))
        #expect(rig.snapshot.question?.kind == .open)
        rig.to(2)
        rig.take()
        rig.handle(.answer(true))
        #expect(rig.take() == [], "a coding session cannot borrow the confirm keys")
    }
}
