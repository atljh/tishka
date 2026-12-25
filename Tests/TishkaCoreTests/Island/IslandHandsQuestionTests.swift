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

    /// Typing takes a hand, as a click does: under his question a typed yes or no is the answer.
    @Test(arguments: [("да", [true], false), ("Yes, please!", [true], false), ("ок", [true], false), ("Продолжай", [true], false), ("вернись", [], true), ("нет", [false], false), ("No, to Ivan", [false], true),
                      ("стоп", [false], true), ("да, но сначала добавь Марину", [], true), ("and add Marina", [], true), ("тишка", [], true)] as [(String, [Bool], Bool)])
    func aTypedYesOrNoIsTheAnswer(typed: String, answers: [Bool], passedOn: Bool) {
        let rig = IslandRig()
        rig.post(.hands(.needsYou, "Send the message to Anna?", confirm: ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(120))))
        rig.to(1)
        rig.take()
        #expect(rig.snapshot.takesWords)
        rig.handle(.sendChat(typed))
        let expected: [Island.Effect] = answers.map { .answerConfirm("c1", $0) } + (passedOn ? [.sendChat(typed)] : [])
        #expect(rig.take().filter { $0 != .holdConfirmKeys(false) } == expected)
    }

    /// One pass both arms the question and sends the words, when their Return comes a hair before the island's own timer.
    /// They come straight back in and take the question off: ⌘↩ and ⌘⎋ must not stay taken from every other app.
    @Test func wordsSentJustAsTheQuestionArmsLeaveItsKeysFree() {
        let rig = IslandRig()
        rig.post(.hands(.needsYou, "Send it?", confirm: ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(120))))
        rig.take()
        rig.island.effects.sendChat = { [island = rig.island] _ in island.post(.hands(.working, "OK")) }
        rig.late(0.6)
        rig.handle(.sendChat("add Marina first"))
        #expect(rig.snapshot.question == nil && rig.take().last == .holdConfirmKeys(false))
        rig.post(.hands(.needsYou, "Send it to both?", confirm: ConfirmRequest(id: "c2", deadline: IslandRig.start.addingTimeInterval(120))))
        rig.pass(1)
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(true)], "and the next question gets them")
    }

    @Test func aTypedYesWithNothingToAnswerIsAMessage() {
        let rig = IslandRig()
        rig.handle(.sendChat("да"))
        #expect(rig.take() == [.sendChat("да")])
        rig.post(.hands(.needsYou, "Send it?", confirm: ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(120))))
        rig.take()
        rig.handle(.sendChat("да"))
        #expect(rig.take() == [.sendChat("да")], "the question has only just come up: nobody can have read it")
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
        rig.handle(.openTile("hands"))
        #expect(rig.snapshot.question?.kind == .confirm(asked: IslandRig.start, deadline: deadline, answered: true), "what was asked, without the buttons")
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
        #expect(rig.take() == [.answerConfirm("c1", true), .holdConfirmKeys(false)])
        #expect(rig.snapshot.question == nil, "the user has been to api meanwhile")
        #expect(rig.snapshot.line?.text == "Needs you · api")
    }

    @Test func whatHandsAskedGoesWithItsKeysWhenTheyEnd() {
        let confirm = ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(120))
        let asks: [IslandEvent] = [.hands(.needsYou, "Send it?", confirm: confirm),
                                   .hands(.needsYou, "I need one more permission", setup: SetupState(accessibility: true, screen: false))]
        let ends: [IslandEvent] = [.hands(.done, "Message sent", app: "Mail"), .hands(.failed, "I lost the window", turnEnded: true),
                                   .hands(.failed, "I lost the window"), IslandEvent(session: SessionID.hands, text: "Stopped", interrupted: true)]
        for ask in asks {
            for end in ends {
                for others in [[], ["api"]] {
                    let rig = IslandRig(sounds: false)
                    for id in others { rig.post(.session(id, .needsYou, "needs your OK: git push")) }
                    rig.post(ask)
                    rig.to(2)
                    #expect(rig.take() == (ask.confirm == nil ? [] : [.holdConfirmKeys(true)]))
                    rig.post(end)
                    #expect(rig.take() == (ask.confirm == nil ? [] : [.holdConfirmKeys(false)]), "\(end)")
                    #expect(rig.snapshot.question?.session == others.first, "\(end)")
                    #expect(rig.snapshot.waitingCount == others.count)
                    #expect(rig.island.sessions.summary == (others.isEmpty ? "All quiet" : "1 needs you"), "and he is at rest: \(end)")
                    rig.handle(.answer(true))
                    rig.pass(5)
                    #expect(rig.take() == [])
                }
            }
        }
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

    /// Nobody has answered the first, or it is said to be the same one: what the card says now is
    /// not what a finger on its way down has read.
    @Test(arguments: [("Send the message?", "c2", 120.0), ("Delete every file in Documents?", "c1", 120), ("Open Mail?", "c1", 60)])
    func aConfirmThatChangesUnderTheKeysArmsAnew(text: String, id: String, seconds: TimeInterval) {
        let rig = IslandRig()
        rig.post(.hands(.needsYou, "Open Mail?", confirm: ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(120))))
        rig.to(5)
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(true)])

        let deadline = IslandRig.start.addingTimeInterval(seconds)
        rig.post(.hands(.needsYou, text, confirm: ConfirmRequest(id: id, deadline: deadline)))
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(false)])
        #expect(rig.snapshot.question?.text == text)
        #expect(rig.snapshot.question?.kind == .confirm(asked: rig.now, deadline: deadline, answered: false))
        rig.to(5.5)
        rig.handle(.answer(true))
        #expect(rig.take() == [])
        rig.to(5.7)
        #expect(rig.take() == [.holdConfirmKeys(true)])

        rig.handle(.answer(true))
        #expect(rig.take() == [.answerConfirm(id, true), .holdConfirmKeys(false)])
        rig.post(.hands(.needsYou, text, confirm: ConfirmRequest(id: id, deadline: deadline)))
        rig.handle(.answer(false))
        #expect(rig.take() == [], "the same request again is no news: it has its answer")
    }

    @Test func aRequestNeverShowsTheWordsOfTheOneBeforeIt() {
        let rig = IslandRig()
        let deadline = IslandRig.start.addingTimeInterval(120)
        rig.post(.hands(.needsYou, "Open Mail?", confirm: ConfirmRequest(id: "c1", deadline: deadline)))
        rig.to(1)
        rig.take()
        rig.post(.hands(.needsYou))
        #expect(rig.snapshot.question?.text == "Open Mail?", "he still waits, and says no more than that: the request stands")
        #expect(rig.take() == [])
        rig.post(.hands(.needsYou, confirm: ConfirmRequest(id: "c2", deadline: deadline)))
        #expect(rig.snapshot.question?.text == "Waiting for you")
    }

    /// The end of a line is where a second command hides: what the card would have to cut cannot be allowed.
    @Test func allowIsOnlyForWhatIsShownToItsLastWord() {
        let rig = IslandRig()
        let longest = "Press Return in Terminal? I typed “" + String(repeating: "x", count: 463) + "”."
        #expect(longest.unicodeScalars.count == 500)
        func ask(_ id: String, _ text: String) {
            rig.post(.hands(.needsYou, text, confirm: ConfirmRequest(id: id, deadline: IslandRig.start.addingTimeInterval(120))))
        }
        ask("c1", " \(longest)\n")
        #expect(rig.snapshot.question?.text == longest)
        rig.to(5)
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(true)])
        ask("c1", longest.replacingOccurrences(of: "x”.", with: ";”."))
        rig.handle(.answer(true))
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(false)], "another command, down to its last character: another question")

        rig.to(10)
        rig.take()
        ask("c2", longest + "!")
        #expect(rig.snapshot.question?.kind == .notice)
        #expect(rig.snapshot.question?.text.hasPrefix("Too long to show you whole, so I won't do it: Press Return in Terminal?") == true)
        rig.to(20)
        rig.handle(.answer(true))
        #expect(rig.take() == [.chime(.needsYou), .holdConfirmKeys(false)], "no keys and no answer, which hands counts as a no")

        ask("c3", "Run e" + String(repeating: "\u{301}", count: 5000) + "; rm -rf ~?")
        #expect(rig.snapshot.question?.kind == .notice, "sixteen characters, and the end is cut off all the same")

        rig.post(.hands(.needsYou, longest))
        #expect(rig.snapshot.question?.text == longest.prefix(239) + "…", "with nothing to allow it is cut like any other")
    }

    @Test func aConfirmThatLapsedMakesWay() {
        let rig = IslandRig()
        rig.watch = { $0.question?.session ?? "-" }
        rig.post(.hands(.needsYou, "Delete 3 files?", confirm: ConfirmRequest(id: "c1", deadline: IslandRig.start.addingTimeInterval(45))))
        rig.to(30)
        rig.post(.session("api", .needsYou, "git push?"))
        rig.to(60)
        #expect(rig.diary == ["0.0 -", "0.0 hands", "45.0 api", "57.0 -"], "hands have not said a word since")
        #expect(rig.snapshot.line?.text == "Needs you · api")
    }

    @Test func theChecklistMakesWayWhileTheUserIsInSettings() {
        let rig = IslandRig()
        rig.watch = { $0.question?.session ?? "-" }
        rig.post(.hands(.needsYou, "I need two permissions", setup: SetupState(accessibility: false, screen: false)))
        rig.to(3)
        rig.handle(.openQuestion)
        rig.to(5)
        rig.post(.session("api", .needsYou, "git push?"))
        rig.to(10)
        rig.post(.hands(.needsYou, "I need two permissions", setup: SetupState(accessibility: true, screen: false)))
        rig.to(40)
        #expect(rig.diary == ["0.0 -", "0.0 hands", "3.0 -", "5.0 api", "10.0 hands", "22.0 -", "35.0 api"],
                "back for a moment to show the first tick, and api is reminded of as if nothing had been")
    }

    @Test func hisTileShowsWhatHeAskedAlsoBesideAnOlderQuestion() {
        let rig = IslandRig()
        rig.watch = { $0.question?.session ?? "-" }
        rig.post(.session("api", .needsYou, "git push?"))
        rig.to(20)
        rig.post(.hands(.needsYou, "Which Anna do you mean?"))
        rig.to(40)
        rig.handle(.openTile("hands"))
        rig.to(110)
        #expect(rig.diary == ["0.0 -", "0.0 api", "12.0 -", "20.0 api", "36.0 -", "40.0 hands", "52.0 -", "60.0 api", "66.0 -", "90.0 api",
                              "96.0 hands", "102.0 -"], "that was its first turn: what comes after api's last is a reminder")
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
        rig.handle(.openTile("hands"))
        #expect(rig.take() == [.openPermissions(granted)])
        #expect(rig.snapshot.question == nil, "his tile is as good as the button")
        rig.rest()
        #expect(rig.take() == [])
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
