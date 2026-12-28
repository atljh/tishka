import Foundation
import Testing
@testable import TishkaCore

/// Whole tasks, from the first word to the last event, on a scripted model and a fake Mac.
@MainActor @Suite(.timeLimit(.minutes(5))) struct HandsTaskTests {
    let rig = Rig()

    // MARK: - How a task begins and ends

    @Test func aTaskRunsItsActionsAndEndsWithTheModelsLastSentence() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(("plan", ["steps": "1. Press Item 2\n2. Say so"]), ("press_element", ["element": 2, "say": "Step 1: pressing it"])),
                     .says("I pressed Item 2."))
        let outcome = await rig.engine.run(task: "do item 2")

        #expect(outcome == HandsOutcome(state: .done, actions: ["Pressing “Item 2”"], notes: ["Step 1: pressing it", "I pressed Item 2."], app: "TextEdit"))
        #expect(rig.desktop.inputs == [.pressElement(2)])
        // The island hears "Getting ready" first and "no more work" last, and one closing event.
        #expect(rig.works.first == WorkStatus(doing: "Getting ready", task: "do item 2", step: 0))
        #expect(rig.works.last == .some(nil))
        #expect(rig.works.contains(WorkStatus(doing: "Looking at TextEdit", task: "do item 2", step: 1)))
        #expect(rig.works.contains(WorkStatus(doing: "Pressing “Item 2”", task: "do item 2", step: 1)))
        #expect(rig.last == IslandEvent(session: SessionID.hands, mood: .done, text: "I pressed Item 2.", meta: "2 steps", project: "TextEdit"))
        #expect(rig.statuses == ["On it", "Step 1: pressing it", "I pressed Item 2."])
        #expect(rig.desktop.began == 1 && rig.desktop.ended == 1)
        #expect(!rig.engine.isBusy)
    }

    @Test func oneTaskAtATime() async {
        rig.llm.then(.hang)
        async let first = rig.engine.run(task: "something long")
        await rig.eventually("the first task reached the model") { rig.llm.requests.count == 1 }
        let events = rig.events.count

        let second = await rig.engine.run(task: "another")
        #expect(second == HandsOutcome(state: .failed, error: "My hands are busy with another task. Press Esc twice to stop it."))
        #expect(await rig.tell("scroll down") == "My hands are busy with another task. Press Esc twice to stop it.")
        #expect(rig.events.count == events, "being busy is said to the caller only")
        #expect(rig.engine.isBusy)

        rig.engine.stop()
        #expect(await first.state == .stopped)
    }

    @Test func aReplyWithNothingInItEndsWithoutAClaim() async {
        rig.llm.then(.says(""))
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome.state == .stopped)
        #expect(outcome.notes == ["I didn't do anything on your Mac for that one."])
        #expect(rig.last?.mood == .failed && rig.last?.turnEnded == true && rig.last?.meta == "1 step")
    }

    @Test func aRefusalSaysSoAndEndsTheTask() async {
        rig.llm.then(.reply(LLMReply(turn: LLMAssistantTurn(text: "", toolCalls: [LLMToolCall(id: "1", name: "type", arguments: ["text": "x", "say": ""])]), stop: .refusal)))
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome.state == .refused && outcome.notes == ["I declined that one."])
        #expect(rig.desktop.inputs.isEmpty, "nothing of a refused reply runs")
    }

    @Test func stopEndsATaskAtOnce() async {
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "long")
        await rig.eventually("the model is being asked") { rig.llm.requests.count == 1 }
        rig.engine.stop()
        rig.engine.absence(.locked, true)   // he may stop him and lock the Mac: the first reason is the one that counts
        let outcome = await running
        #expect(outcome.state == .stopped && outcome.notes == ["You stopped me."])
        // The user's own doing: the island is told it was interrupted, not that something failed.
        #expect(rig.last?.interrupted == true && rig.last?.mood == nil)
        #expect(rig.desktop.ended == 1 && rig.works.last == .some(nil))
    }

    /// The quick check can take twenty seconds, and a disk that has to wake up nearly as long.
    @Test func whatHeHasGivenUpIsNeitherAskedAboutNorOpened() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message")
        rig.llm.quickCheck(.says("no idea"))
        rig.llm.duringCheck { [rig] in await rig.engine.stop() }
        rig.llm.then(.calls(Tool.key("Return")))
        #expect(await rig.engine.run(task: "send it").notes == ["You stopped me."])
        rig.desktop.opener = { [rig] _ in
            rig.engine.stop()
            return HandsOpener(name: "Finder", usual: true, folder: true)
        }
        rig.llm.then(.calls(Tool.open("~/Documents")))
        #expect(await rig.engine.run(task: "open my documents").notes == ["You stopped me."])
        #expect(rig.questions.isEmpty && rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty)
    }

    @Test func escTwiceStopsThroughTheDesktop() async {
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "long")
        await rig.eventually("listening for Esc") { rig.desktop.onStop != nil && rig.llm.requests.count == 1 }
        rig.desktop.onStop?()
        #expect(await running.notes == ["You stopped me."])
    }

    @Test func stopInterruptsAWaitAndAHeldKey() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(("wait", ["seconds": 30, "say": ""])))
        async let waiting = rig.engine.run(task: "wait")
        await rig.eventually("the wait started") { rig.clock.waits.contains(30) }
        rig.engine.stop()
        #expect(await waiting.notes == ["You stopped me."])

        let held = Rig()
        held.show(fiveLinks)
        held.llm.then(.calls(("hold_key", ["keys": "down", "seconds": 200, "say": ""])))
        held.desktop.during = { [clock = held.clock] input in
            if case .holdKey(_, let seconds) = input { try await clock.sleep(until: clock.now.addingTimeInterval(seconds)) }
        }
        async let holding = held.engine.run(task: "hold")
        await held.eventually("the key is down") { held.clock.waits.contains(200) }
        held.engine.stop()
        #expect(await holding.notes == ["You stopped me."])
        #expect(held.desktop.inputs.isEmpty && held.desktop.ended == 1, "ending lets go of every key and button")
    }

    @Test func fiveMinutesIsTheLimitQuestionsIncluded() async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.llm.then(.calls(("press_element", ["element": 1, "say": ""])))
        rig.onQuestion = { [clock = rig.clock] confirm in #expect(confirm.deadline == clock.now.addingTimeInterval(120)) }
        async let running = rig.engine.run(task: "send it")
        await rig.eventually("asked") { rig.questions == ["Click “Send” in TextEdit?"] }
        rig.clock.advance(by: 121)   // no answer is a no
        await rig.eventually("carried on") { rig.llm.requests.count == 2 }
        #expect(rig.statuses.contains("OK, not doing that"))
        #expect(rig.desktop.inputs.isEmpty)
        _ = await running

        // The question may not outlive the task: its deadline is the nearer of the two.
        let near = Rig()
        near.show([button(1, "Send")] + fiveLinks.dropFirst())
        near.llm.before { [clock = near.clock] n in if n == 1 { clock.advance(by: 240) } }
        near.llm.then(.calls(Tool.press(1)))
        near.answers = [false]
        _ = await near.engine.run(task: "send it")
        #expect(near.events.compactMap(\.confirm).map { $0.deadline.timeIntervalSince(near.clock.now) } == [60])

        let late = Rig()
        late.llm.then(.hang)
        async let slow = late.engine.run(task: "slow")
        await late.eventually("asked the model") { late.llm.requests.count == 1 }
        late.clock.advance(by: 301)
        let outcome = await slow
        #expect(outcome.state == .stopped && outcome.notes == ["I stopped after 5 minutes."])
        #expect(late.last?.mood == .failed && late.last?.turnEnded == true)

        // It can run out while he looks. The timer is heard only after that, and by then he would have clicked.
        let last = Rig()
        last.show(fiveLinks)
        last.desktop.whilePointing = { [clock = last.clock] in clock.advance(by: 301) }
        last.llm.then(.calls(Tool.click(5, 5)))
        #expect(await last.engine.run(task: "click").notes == ["I stopped after 5 minutes."] && last.desktop.inputs.isEmpty)
    }

    @Test func aClockSetBackMakesNoTaskLonger() async {
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "slow")
        await rig.eventually("asked the model") { rig.llm.requests.count == 1 }
        rig.clock.advance(by: 60)
        rig.clock.setBack(by: 3600)
        rig.clock.advance(by: 241)
        await rig.eventually("ran out of time") { rig.desktop.ended == 1 }
        rig.engine.stop()   // had it not
        #expect(await running.notes == ["I stopped after 5 minutes."])
    }

    /// The user pulls the cable while the model thinks: its points are those of a picture of the other display.
    @Test func nothingIsClickedOnAnotherDisplayThanTheOneHeSaw() async {
        rig.show(fiveLinks)
        rig.llm.before { [rig] n in if n == 1 { await MainActor.run { rig.desktop.screenSize = CGSize(width: 1512, height: 982) } } }
        rig.llm.then(.calls(Tool.click(700, 500), Tool.click(720, 520)))
        rig.llm.then(.calls(Tool.click(700, 500)))
        _ = await rig.engine.run(task: "click")
        #expect(rig.llm.text(2).contains("the display changed") && rig.llm.text(2).contains("Screen: 1000x649 pixels."))
        #expect(rig.desktop.inputs.compactMap { if case .click(let at, _, _, _) = $0 { at.x.rounded() } else { nil } } == [1058], "once, where the new picture has it")
    }

    @Test func thirtyStepsIsTheLimit() async {
        rig.show(fiveLinks)
        for n in 1...31 { rig.llm.then(.calls(Tool.key("Down", times: n))) }
        let outcome = await rig.engine.run(task: "keep going")
        #expect(outcome.state == .stopped && outcome.notes.last == "I stopped after 30 steps.")
        #expect(rig.llm.requests.count == 30)
        #expect(rig.last?.meta == "30 steps")
        #expect(outcome.actions.count == 10, "the record keeps the last ten actions")
    }

    @Test func theFourthIdenticalStepIsGoingInCircles() async {
        rig.show(fiveLinks)
        for _ in 1...6 { rig.llm.then(.calls(("press_element", ["element": 3, "say": ""]))) }
        let outcome = await rig.engine.run(task: "again")
        #expect(outcome.notes.last == "I was going in circles, so I stopped.")
        #expect(rig.llm.requests.count == 4)
    }

    @Test func twoStepsTakingTurnsIsGoingInCirclesToo() async {
        rig.show(fiveLinks)
        for n in 1...10 { rig.llm.then(.calls(("press_element", ["element": JSONValue(n % 2 + 1), "say": ""]))) }
        let outcome = await rig.engine.run(task: "back and forth")
        #expect(outcome.notes.last == "I was going in circles, so I stopped.")
        #expect(rig.llm.requests.count == 6)
    }

    @Test func whoOnlyPlansIsLedOn() async {
        rig.show(fiveLinks)
        let plan: (String, JSONValue) = ("plan", ["steps": "1. Press Item 2"])
        rig.llm.then(.calls(plan), .calls(plan), .calls(Tool.press(2)), .says("Pressed it."))
        let outcome = await rig.engine.run(task: "do Item 2")
        #expect(outcome.state == .done)
        let mayPlan = rig.llm.requests.map { request in request.tools.contains { $0.name == "plan" } }
        #expect(mayPlan == [true, true, false, true])
    }

    @Test func anErrorBeforeAnythingWasDoneGoesToTheCaller() async {
        rig.llm.then(.fail(LLMError(kind: .rateLimited, provider: .claude, message: "Claude is busy right now. Try again in a minute.")))
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome == HandsOutcome(state: .failed, app: "TextEdit", error: "Claude is busy right now. Try again in a minute."))
        #expect(rig.last?.text == "Claude is busy right now. Try again in a minute." && rig.last?.mood == .failed)
    }

    @Test func anErrorAfterActingSaysWhatWasDoneBefore() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(("press_element", ["element": 1, "say": ""]), ("key", ["keys": "cmd+t", "repeat": 1, "say": ""])),
                     .fail(CocoaError(.fileNoSuchFile)))
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome.state == .stopped)
        #expect(outcome.notes == ["Something went wrong with my hands. Before that I did: Pressing “Item 1”, Pressing cmd+t."])
        #expect(outcome.actions == ["Pressing “Item 1”", "Pressing cmd+t"])
    }

    @Test func aBrainThatCannotSeeIsToldSoBeforeAnythingElse() async {
        rig.llm.can(images: false)
        rig.desktop.granted = SetupState(accessibility: false, screen: false)
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome.state == .failed)
        #expect(outcome.error?.contains("Claude, Gemini, or a local model with vision") == true)
        #expect(rig.desktop.requested.isEmpty && rig.llm.requests.isEmpty, "no permission is asked for a task that cannot run")

        let other = Rig()
        other.llm.can(problem: "Add a Claude key in Settings first.")
        #expect(await other.engine.run(task: "do it").error == "Add a Claude key in Settings first.")
    }

    @Test func anEmptyTaskIsNotATask() async {
        #expect(await rig.engine.run(task: "  \n ").state == .failed)
        #expect(rig.events.isEmpty && rig.works.isEmpty)
    }

    // MARK: - Where a task works

    @Test func theTaskStaysInItsAppUnlessHeMovedItHimself() async {
        let notes = HandsApp(name: "Notes", bundleID: "com.apple.Notes", pid: 20)
        rig.desktop.running = [rig.desktop.front!, notes, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Notes")
        rig.show(fiveLinks, app: "Mail")
        rig.llm.then(.calls(Tool.wait(1)), .calls(Tool.press(1)), .says("Done."))
        rig.answers = [true]
        rig.desktop.during = { [rig] _ in rig.desktop.front = notes }   // what he presses in step 2 opens Notes
        async let running = rig.engine.run(task: "stay")
        await rig.eventually("waiting") { rig.isWaiting }
        rig.desktop.front = mail   // during step 1, which only looks, the user clicks into Mail
        rig.clock.advance(by: 1)
        let outcome = await running

        #expect(rig.desktop.reads == ["TextEdit", "TextEdit", "Notes"] && !rig.desktop.compared.contains("Mail"), "Mail was the user's doing and is never read")
        #expect(outcome.app == "Notes")
        #expect(rig.last?.project == "Notes")
    }

    /// Only a press, a key or an `open` brings another app forward. Whoever comes right after he typed or waited is the user's.
    @Test(arguments: [false, true]) func aSwitchRightAfterHeTypedIsTheUsersDoing(waits: Bool) async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show([button(1, "Divorce papers", role: "AXStaticText")] + fiveLinks.dropFirst(), app: "Mail")
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", app: "TextEdit", value: "")
        rig.answers = [true]
        let typing = Tool.type("Dear diary, ")
        rig.llm.then(waits ? .calls(typing, Tool.wait(3)) : .calls(typing), .calls(Tool.type("today")), .says("Done."))
        rig.llm.before { [rig] n in await MainActor.run { if n == 2, !waits { rig.desktop.front = mail } } }
        async let running = rig.engine.run(task: "write my diary")
        if waits {
            await rig.eventually("waiting") { rig.isWaiting }
            rig.desktop.front = mail
            rig.clock.advance(by: 3)
        }
        #expect(await running.app == "TextEdit")
        #expect(!rig.desktop.reads.contains("Mail") && !rig.desktop.meant.contains("Mail"))
        #expect(!rig.llm.requests.indices.contains { rig.llm.text($0 + 1).contains("Divorce") }, "nothing of it goes to the model")
        #expect(rig.questions == ["You are in Mail now. Go back to TextEdit and carry on?"])
    }

    /// An alert of macOS stands under the name of a helper that nobody knows.
    @Test func anAlertOfTheSystemIsCalledThat() async {
        let alert = HandsApp(name: "UserNotificationCenter", bundleID: "com.apple.UserNotificationCenter", pid: 77)
        rig.desktop.running = [rig.desktop.front!, alert]
        rig.answers = [true]
        rig.llm.then(.calls(Tool.type("a")), .calls(Tool.type("b")))
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.desktop.front = alert } } }
        _ = await rig.engine.run(task: "write")
        #expect(rig.questions == ["macOS is asking you something. Go back to TextEdit and carry on?"])
    }

    /// The user clicked, so whatever is in front now is theirs, even right after something he pressed.
    @Test func aSwitchByTheUsersOwnHandIsNeverFollowed() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Mail")
        rig.answers = [true]
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)), .says("Done."))
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { (rig.desktop.front, rig.desktop.user.acts) = (mail, 1) } } }
        #expect(await rig.engine.run(task: "stay").app == "TextEdit")
        #expect(!rig.desktop.reads.contains("Mail") && rig.questions.count == 1)
    }

    /// A game takes ten seconds to start. It did not run when he pressed "Play", so it is his doing however late it comes.
    @Test func anAppThatHeStartedIsFollowedHoweverLateItComes() async {
        let game = HandsApp(name: "Game", pid: 3)
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Game")
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.screenshot), .calls(Tool.screenshot), .says("Done."))
        rig.llm.before { [rig] n in
            await MainActor.run { if n == 3 { (rig.desktop.front, rig.desktop.running) = (game, rig.desktop.running + [game]) } }
        }
        #expect(await rig.engine.run(task: "start the game").app == "Game")
        #expect(rig.questions.isEmpty && rig.desktop.reads == ["TextEdit", "TextEdit", "TextEdit", "Game"])
    }

    @Test func whoeverComesForwardDuringAQuestionIsTheUsers() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.show(fiveLinks, app: "Mail")
        rig.onQuestion = { [rig] confirm in
            rig.desktop.front = mail
            rig.engine.answer(confirm.id, approved: false)
        }
        rig.llm.then(.calls(Tool.press(2), Tool.press(1)), .calls(Tool.press(3)))
        _ = await rig.engine.run(task: "send it")
        #expect(!rig.desktop.reads.contains("Mail") && !rig.desktop.meant.contains("Mail"))
    }

    // MARK: - Circles

    /// The same step seven times, and another screen each time: that is how a long page is read.
    @Test(arguments: ["scroll", "PageDown", "press"]) func aLongPageIsNoCircle(how: String) async {
        var at = 1
        func show() { rig.show((1...8).map { button($0, "Paragraph \(at).\($0)", role: "AXStaticText") } + [button(9, "Next")]) }
        show()
        rig.desktop.during = { _ in at += 1; show() }
        let step: (String, JSONValue) = switch how {
        case "scroll": ("scroll", ["x": 500, "y": 300, "direction": "down", "amount": 10, "modifiers": "", "say": "Reading on"])
        case "PageDown": Tool.key("PageDown")
        default: Tool.press(9)
        }
        for _ in 1...7 { rig.llm.then(.calls(step)) }
        rig.llm.then(.says("It takes three eggs."))
        #expect(await rig.engine.run(task: "read to the end").notes.last == "It takes three eggs.")
        #expect(at == 8)
    }

    // MARK: - What was cut short

    /// Stopped right after he opened a page: the page is open, and the record has to say so.
    @Test func whatWasDoneWhenHeWasStoppedIsOnTheRecord() async {
        rig.show(fiveLinks)
        var pauses = HandsPauses.none
        pauses.afterOpen = 0.8
        let engine = HandsEngine(llm: rig.llm, desktop: rig.desktop, mac: rig.mac, work: { _ in }, post: { _ in }, clock: rig.clock, home: "/Users/me", pauses: pauses)
        rig.desktop.opens = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        rig.llm.then(.calls(Tool.open("https://example.com/unsubscribe?u=42")))
        async let running = engine.run(task: "open it")
        await rig.eventually("opened, and waiting for it") { rig.desktop.opened.count == 1 && rig.clock.waits.contains { abs($0 - 0.8) < 0.01 } }
        engine.stop()
        #expect(await running.actions == ["Opening https://example.com/unsubscribe?u=42"])

        // Stopped, or cut off by another app, in the middle of a long text.
        for stops in [true, false] {
            let cut = Rig()
            cut.show(fiveLinks)
            cut.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", app: "TextEdit", value: "")
            cut.desktop.during = { [cut] action in
                guard action.text != nil else { return }
                if stops { cut.engine.stop(); try Task.checkCancellation() } else { throw HandsError("something else has the keyboard now", partly: true) }
            }
            cut.llm.then(.calls(Tool.type("long text")), .says("I couldn't finish."))
            let actions = await cut.engine.run(task: "type it").actions
            #expect(actions.count == 1 && actions[0].hasSuffix(" (cut short)"), "\(actions)")
        }
    }

    @Test func whileAnInstantQuestionWaitsHeSaysThatAndNothingAboutEsc() async {
        rig.onQuestion = { _ in }
        async let reply = rig.tell("press cmd+q")
        await rig.eventually("asked") { rig.questions.count == 1 }
        #expect(await rig.tell("open Safari") == "I'm still waiting for your answer to my last question.")
        #expect(await rig.engine.run(task: "do something").error == "I'm still waiting for your answer to my last question.")
        rig.engine.stop()
        _ = await reply
    }

    @Test func anAppThatIsSlowToComeForwardStillGetsTheTask() async {
        let safari = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        rig.desktop.running = [rig.desktop.front!, safari]
        rig.desktop.opens = safari
        rig.desktop.opensAtOnce = false
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Safari")
        rig.llm.then(.calls(Tool.open("Safari")), .calls(Tool.screenshot))
        let outcome = await rig.engine.run(task: "look something up")
        #expect(rig.desktop.reads == ["TextEdit", "Safari", "Safari"], "the app it was opened from does not take the task back")
        #expect(rig.desktop.front?.name == "Safari" && outcome.app == "Safari")
    }

    /// A few more looks take less time than a step of the model's.
    @Test func anAppThatIsOnlyStartingIsWaitedFor() async {
        rig.desktop.opens = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        rig.show(fiveLinks)
        var silent = HandsScreen()
        silent.silent = true
        rig.desktop.lists["Safari"] = silent
        rig.llm.then(.calls(Tool.open("Safari")), .says("Done."))
        async let running = rig.engine.run(task: "look something up")
        await rig.eventually("waiting for it") { rig.clock.waits.contains(HandsLimits.frontPoll) }
        rig.show(fiveLinks, app: "Safari")
        rig.clock.advance(by: HandsLimits.frontPoll)
        _ = await running
        #expect(rig.desktop.reads == ["TextEdit", "Safari", "Safari"] && rig.llm.text(2).contains("Item 1"))

        // One that he starts out in hangs.
        rig.desktop.lists["Safari"] = silent
        _ = await rig.engine.run(task: "look something up")
        #expect(rig.desktop.reads.count == 4 && rig.llm.text(3).contains("the app does not answer"))
    }

    /// A browser begins to say what is on its pages when he first asks, and the model's first look must not be the one at the
    /// toolbar alone. A page that never says anything is only a moment lost.
    @Test func aPageThatIsOnlyJustDescribedIsLookedAtAgain() async {
        let clock = LeapingClock(), rig = Rig(clock: clock, pauses: .none)
        rig.show([button(1, "Reload")])
        rig.desktop.lists["TextEdit"]?.woken = true
        rig.desktop.whileReading = { if rig.desktop.reads.count == 2 { rig.show(fiveLinks) } }
        rig.llm.then(.calls(Tool.press(1)), .says("Done."))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.llm.text(1).contains("Item 5") && !rig.llm.text(1).contains("Reload") && clock.passed == 200)
        #expect(rig.desktop.reads.count == 4)
        rig.desktop.whileReading = {}
        rig.desktop.lists["TextEdit"]?.woken = true
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.reads.count == 5 + HandsLimits.wakeLooks && clock.passed == 700)
    }

    /// The Finder says nothing for a moment while it makes a new folder.
    @Test func anAppBusyWithWhatHeDidIsAskedAgain() async {
        var silent = HandsScreen()
        silent.silent = true
        rig.show(fiveLinks)
        rig.desktop.during = { [rig] _ in rig.desktop.lists["TextEdit"] = silent }
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)), .says("Done."))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("waiting for it") { rig.clock.waits.contains(HandsLimits.frontPoll) }
        rig.show(fiveLinks)
        rig.clock.advance(by: HandsLimits.frontPoll)
        // This time it hangs, and the model hears of it soon.
        for looks in 1...HandsLimits.busyLooks {
            await rig.eventually("look \(looks)") { rig.desktop.reads.count == 3 + looks && rig.clock.waits.contains(HandsLimits.frontPoll) }
            rig.clock.advance(by: HandsLimits.frontPoll)
        }
        #expect(await running.state == .done)
        #expect(rig.llm.text(2).contains("Item 1") && rig.llm.text(3).contains("the app does not answer") && rig.desktop.reads.count == 4 + HandsLimits.busyLooks)
    }

    @Test func whenAnotherAppOpensInsteadThatOneGetsTheTask() async {
        // A launcher hands over to the app it starts.
        let launcher = HandsApp(name: "Launcher", pid: 2), game = HandsApp(name: "Game", pid: 3)
        rig.desktop.running = [rig.desktop.front!, launcher, game]
        rig.desktop.installed["Launcher"] = "/Applications/Test Launcher.app"
        rig.desktop.opens = launcher
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Game")
        rig.llm.then(.calls(Tool.open("Launcher")), .says("Done."))
        rig.llm.before { [rig] n in await MainActor.run { if n == 1 { rig.desktop.opensAtOnce = false } } }
        rig.desktop.whileOpening = { [rig] in rig.desktop.front = game }
        #expect(await rig.engine.run(task: "start the game").app == "Game")
        #expect(rig.desktop.reads == ["TextEdit", "Game"])
    }

    /// The user reads his mail while a task works in TextEdit. Whatever becomes of TextEdit, the task does not move into Mail.
    @Test func whenTheTasksAppClosesTheTaskEnds() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Mail")
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.screenshot), .calls(Tool.press(2)), .calls(Tool.press(3)))
        rig.llm.before { [rig] n in await MainActor.run { if n == 3 { (rig.desktop.front, rig.desktop.running) = (mail, [mail]) } } }
        let outcome = await rig.engine.run(task: "stay")
        #expect(outcome.state == .stopped && outcome.notes == ["TextEdit closed, so I stopped. Before that I did: Pressing “Item 1”."])
        #expect(rig.desktop.inputs == [.pressElement(1)] && !rig.desktop.reads.contains("Mail"))
    }

    @Test func anAppThatOnlyWouldNotComeForwardKeepsItsTask() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Mail")
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.screenshot), .calls(Tool.press(2)), .calls(Tool.press(3)), .calls(Tool.press(4)))
        rig.llm.before { [rig] n in await MainActor.run { if n == 3 { (rig.desktop.front, rig.desktop.slowToCome) = (mail, 1) } } }
        rig.answers = [true]   // once is enough
        let outcome = await rig.engine.run(task: "stay")
        #expect(rig.desktop.inputs == [.pressElement(1), .pressElement(4)], "nothing is pressed while it is not in front")
        #expect(!rig.desktop.reads.contains("Mail") && outcome.app == "TextEdit" && outcome.state == .done)
    }

    @Test func aTaskGoesOnAfterQuittingItsAppItself() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Mail")
        rig.answers = [true]
        rig.llm.then(.calls(Tool.quit("TextEdit"), Tool.press(1)), .calls(Tool.press(2)))
        #expect(await rig.engine.run(task: "quit it and go on").state == .done)
        #expect(rig.desktop.inputs == [.pressElement(2)] && rig.desktop.reads == ["TextEdit", "Mail", "Mail"], "and it looks before it presses anything there")

        // Where nothing else is open there is no app in front at all.
        let alone = Rig()
        alone.desktop.running = [alone.desktop.front!]
        alone.show(fiveLinks)
        alone.answers = [true]
        alone.llm.then(.calls(Tool.quit("TextEdit")), .calls(Tool.open("Safari")))
        #expect(await alone.engine.run(task: "quit it and open Safari").state == .done && alone.desktop.opened.count == 1)
    }

    // MARK: - Nobody at the Mac

    @Test func whileTheScreenIsLockedOrDarkNoTaskBegins() async {
        let word = "Your screen is locked or dark, so I'm not touching anything."
        rig.show(fiveLinks)
        rig.engine.absence(.locked, true)
        rig.engine.absence(.displayAsleep, true)
        #expect(await rig.engine.run(task: "press item 2") == HandsOutcome(state: .failed, error: word))
        for said in ["open Safari", "next tab", "scroll down", "quit Notes", "empty the trash"] { #expect(await rig.tell(said) == word, "\(said)") }
        #expect(rig.desktop.began == 0 && rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty && rig.events.isEmpty && rig.works.isEmpty && rig.llm.requests.isEmpty)
        rig.engine.absence(.displayAsleep, false)
        #expect(await rig.tell("next tab") == word, "lit, and still locked")
        rig.engine.absence(.locked, false)
        #expect(await rig.tell("next tab") == "Done.")
        #expect(await rig.engine.run(task: "press item 2").state == .done)
    }

    @Test func lockingTheScreenEndsTheTaskAndTheNextOneDoesNotBegin() async {
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "long")
        await rig.eventually("thinking") { rig.llm.requests.count == 1 }
        rig.engine.absence(.switchedOut, true)
        #expect(await running.notes == ["I stopped because the screen locked or went dark."])
        #expect(await rig.engine.run(task: "another").state == .failed && rig.llm.requests.count == 1)
    }

    // MARK: - One model

    /// A switch in the menu applies to the next task: the one that runs has shown its screen to the first model already.
    @Test func aTaskKeepsTheModelItBeganWith() async throws {
        let settings = SettingsStore(file: nil), rig = rig
        settings.update { $0.provider = "apple" }
        let engine = HandsEngine(llm: LLMRouter(settings: settings, keys: try keys(), onDevice: rig.llm), desktop: rig.desktop, mac: rig.mac,
                                 work: { _ in }, post: { _ in }, clock: rig.clock, home: "/Users/me", pauses: .none)
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", value: "Hi")
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.key("Return")), .says("Sent."))
        rig.llm.before { n in await MainActor.run { if n == 1 { settings.update { $0.provider = "claude" } } } }
        #expect(await engine.run(task: "send it").state == .done)
        #expect(rig.llm.requests.count == 3 && rig.llm.quickChecks.count == 1 && rig.desktop.inputs.count == 2)
        #expect(await engine.run(task: "send it").state == .failed && rig.llm.requests.count == 3, "there is no key for the one he chose, and the old one is not asked")
    }

    @Test func aPasswordManagerIsNeverRead() async {
        rig.desktop.front = HandsApp(name: "1Password", bundleID: "com.1password.1password", pid: 5)
        rig.show(fiveLinks, app: "1Password")
        rig.llm.then(.says("I can't work in there."))
        _ = await rig.engine.run(task: "copy my password")
        #expect(rig.desktop.reads.isEmpty)
        #expect(rig.llm.text(1).contains("(none: you never see a password manager, on a screenshot neither)"))
    }

    // MARK: - Permissions

    @Test func missingPermissionsShowAChecklistThatTicksAndThenCarriesOn() async {
        rig.desktop.granted = SetupState(accessibility: false, screen: false)
        rig.llm.then(.says("Done."))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("the checklist is up") { rig.events.last?.setup == SetupState(accessibility: false, screen: false) }
        #expect(rig.events.last?.text == "I need two permissions to use your Mac" && rig.events.last?.mood == .needsYou)
        #expect(rig.desktop.requested == [SetupState(accessibility: false, screen: false)])
        await rig.eventually("polled while the checklist is up") { rig.clock.waits.contains(1.5) }

        rig.desktop.granted.accessibility = true
        rig.clock.advance(by: 1.5)
        await rig.eventually("one tick") { rig.events.last?.setup == SetupState(accessibility: true, screen: false) }
        #expect(rig.events.last?.text == "I need one more permission to use your Mac")

        rig.desktop.granted.screen = true
        rig.clock.advance(by: 1.5)
        #expect(await running.state == .done)
        #expect(rig.events.contains(IslandEvent(session: SessionID.hands, mood: .working, text: "All set, on it", setup: SetupState(accessibility: true, screen: true))))
        #expect(rig.desktop.began == 1)
    }

    @Test func afterFourMinutesHeSaysWhichPermissionIsStillMissing() async {
        rig.desktop.granted = SetupState(accessibility: true, screen: false)
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("the checklist is up") { rig.clock.waits.contains(1.5) }
        rig.clock.advance(by: HandsLimits.setupSeconds + 1)
        #expect(await running.error == "Screen Recording is still off. If you just allowed it, quit and reopen Tishka, then ask again.")

        let other = Rig()
        other.desktop.granted = SetupState(accessibility: false, screen: true)
        async let second = other.engine.run(task: "do it")
        await other.eventually("the checklist is up") { other.clock.waits.contains(1.5) }
        other.clock.advance(by: HandsLimits.setupSeconds + 1)
        #expect(await second.error == "I still can't use your Mac. Allow it in my menu: Permissions › Use your Mac (mouse and keyboard).")
    }

    /// Since macOS 27.3 the way to them is long. It is not taken off the task's five minutes.
    @Test func theTaskHasItsFullTimeAfterThePermissions() async {
        rig.desktop.granted = SetupState(accessibility: false, screen: true)
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("the checklist is up") { rig.clock.waits.contains(1.5) }
        rig.clock.advance(by: 200)
        await rig.eventually("still waiting") { rig.clock.waits.contains(1.5) }
        rig.desktop.granted.accessibility = true
        rig.clock.advance(by: 1.5)
        await rig.eventually("at work") { rig.llm.requests.count == 1 }
        rig.clock.advance(by: 200)
        await rig.eventually("more than five minutes after he was asked he has a hundred seconds left") { rig.clock.waits.contains(100) }
        rig.engine.stop()
        #expect(await running.notes == ["You stopped me."])
    }

    @Test func aScreenshotThatFailsSaysWhy() async {
        rig.desktop.shotFails = true
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome.error == "I couldn't take a picture of your screen.")

        // The permission goes away mid-task: the next screenshot says so and opens the right pane.
        let revoked = Rig()
        revoked.show(fiveLinks)
        revoked.llm.then(.calls(("screenshot", ["say": ""])))
        revoked.llm.before { [revoked] _ in
            await MainActor.run {
                revoked.desktop.shotFails = true
                revoked.desktop.granted.screen = false
            }
        }
        let second = await revoked.engine.run(task: "do it")
        #expect(second.error == "I can't see your screen. I have opened System Settings: allow \(AppInfo.name) there, then quit and reopen me.")
        #expect(revoked.desktop.requested == [SetupState(accessibility: true, screen: false)])
    }

    @Test func lookingAtTheScreenForTheChatAsksForThePermissionItNeeds() async throws {
        #expect(try await rig.engine.screenshot() == Data([0xFF, 0xD8, 0xFF, 1]))
        #expect(rig.desktop.shots == [nil])
        rig.desktop.granted.screen = false
        let error = await #expect(throws: HandsError.self) { try await rig.engine.screenshot() }
        #expect(error?.message == "I can't see your screen. I have opened System Settings: allow \(AppInfo.name) there, then quit and reopen me.")
        #expect(rig.desktop.requested == [SetupState(accessibility: true, screen: false)])
    }
}
