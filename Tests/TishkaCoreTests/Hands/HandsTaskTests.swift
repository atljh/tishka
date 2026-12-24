import Foundation
import Testing
@testable import TishkaCore

/// Whole tasks, from the first word to the last event, on a scripted model and a fake Mac.
@MainActor @Suite struct HandsTaskTests {
    let rig = Rig()

    // MARK: - How a task begins and ends

    @Test func aTaskRunsItsActionsAndEndsWithTheModelsLastSentence() async {
        rig.show(fiveButtons)
        rig.llm.then(.calls(("plan", ["steps": "1. Press Item 2\n2. Say so"]), ("press_element", ["element": 2, "say": "Step 1: pressing it"])),
                     .says("I pressed Item 2."))
        let outcome = await rig.engine.run(task: "press item 2")

        #expect(outcome == HandsOutcome(state: .done, actions: ["Pressing “Item 2”"], notes: ["Step 1: pressing it", "I pressed Item 2."], app: "TextEdit"))
        #expect(rig.desktop.inputs == [.press(element: 2)])
        // The island hears "Getting ready" first and "no more work" last, and one closing event.
        #expect(rig.works.first == WorkStatus(doing: "Getting ready", task: "press item 2", step: 0))
        #expect(rig.works.last == .some(nil))
        #expect(rig.works.contains(WorkStatus(doing: "Looking at TextEdit", task: "press item 2", step: 1)))
        #expect(rig.works.contains(WorkStatus(doing: "Pressing “Item 2”", task: "press item 2", step: 1)))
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
        let outcome = await running
        #expect(outcome.state == .stopped && outcome.notes == ["You stopped me."])
        // The user's own doing: the island is told it was interrupted, not that something failed.
        #expect(rig.last?.interrupted == true && rig.last?.mood == nil)
        #expect(rig.desktop.ended == 1 && rig.works.last == .some(nil))
    }

    @Test func escTwiceStopsThroughTheDesktop() async {
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "long")
        await rig.eventually("listening for Esc") { rig.desktop.onStop != nil && rig.llm.requests.count == 1 }
        rig.desktop.onStop?()
        #expect(await running.notes == ["You stopped me."])
    }

    @Test func stopInterruptsAWaitAndAHeldKey() async {
        rig.show(fiveButtons)
        rig.llm.then(.calls(("wait", ["seconds": 30, "say": ""])))
        async let waiting = rig.engine.run(task: "wait")
        await rig.eventually("the wait started") { rig.clock.waits.contains(30) }
        rig.engine.stop()
        #expect(await waiting.notes == ["You stopped me."])

        let held = Rig()
        held.show(fiveButtons)
        held.llm.then(.calls(("hold_key", ["keys": "space", "seconds": 200, "say": ""])))
        held.desktop.during = { [clock = held.clock] input in
            if case .hold(_, let seconds) = input { try await clock.sleep(until: clock.now.addingTimeInterval(seconds)) }
        }
        async let holding = held.engine.run(task: "hold")
        await held.eventually("the key is down") { held.clock.waits.contains(200) }
        held.engine.stop()
        #expect(await holding.notes == ["You stopped me."])
        #expect(held.desktop.inputs.isEmpty && held.desktop.ended == 1, "ending lets go of every key and button")
    }

    @Test func fiveMinutesIsTheLimitQuestionsIncluded() async {
        rig.show([button(1, "Send")] + fiveButtons.dropFirst())
        rig.llm.then(.calls(("press_element", ["element": 1, "say": ""])))
        rig.onQuestion = { [clock = rig.clock] confirm in
            // The question may not outlive the task: its deadline is the nearer of the two.
            #expect(confirm.deadline == clock.now.addingTimeInterval(120))
        }
        async let running = rig.engine.run(task: "send it")
        await rig.eventually("asked") { rig.questions == ["Click “Send”?"] }
        rig.clock.advance(by: 121)   // no answer is a no
        await rig.eventually("carried on") { rig.llm.requests.count == 2 }
        #expect(rig.statuses.contains("OK, not doing that"))
        #expect(rig.desktop.inputs.isEmpty)
        _ = await running

        let late = Rig()
        late.llm.then(.hang)
        async let slow = late.engine.run(task: "slow")
        await late.eventually("asked the model") { late.llm.requests.count == 1 }
        late.clock.advance(by: 301)
        let outcome = await slow
        #expect(outcome.state == .stopped && outcome.notes == ["I stopped after 5 minutes."])
        #expect(late.last?.mood == .failed && late.last?.turnEnded == true)
    }

    @Test func thirtyStepsIsTheLimit() async {
        rig.show(fiveButtons)
        for n in 1...31 { rig.llm.then(.calls(("key", ["keys": .string("f\(n % 12 + 1)"), "repeat": JSONValue(n), "say": ""]))) }
        let outcome = await rig.engine.run(task: "keep going")
        #expect(outcome.state == .stopped && outcome.notes.last == "I stopped after 30 steps.")
        #expect(rig.llm.requests.count == 30)
        #expect(rig.last?.meta == "30 steps")
        #expect(outcome.actions.count == 10, "the record keeps the last ten actions")
    }

    @Test func theFourthIdenticalStepIsGoingInCircles() async {
        rig.show(fiveButtons)
        for _ in 1...6 { rig.llm.then(.calls(("press_element", ["element": 3, "say": ""]))) }
        let outcome = await rig.engine.run(task: "again")
        #expect(outcome.notes.last == "I was going in circles, so I stopped.")
        #expect(rig.llm.requests.count == 4)
    }

    @Test func twoStepsTakingTurnsIsGoingInCirclesToo() async {
        rig.show(fiveButtons)
        for n in 1...10 { rig.llm.then(.calls(("press_element", ["element": JSONValue(n % 2 + 1), "say": ""]))) }
        let outcome = await rig.engine.run(task: "back and forth")
        #expect(outcome.notes.last == "I was going in circles, so I stopped.")
        #expect(rig.llm.requests.count == 6)
    }

    @Test func anErrorBeforeAnythingWasDoneGoesToTheCaller() async {
        rig.llm.then(.fail(LLMError(kind: .rateLimited, provider: .claude, message: "Claude is busy right now. Try again in a minute.")))
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome == HandsOutcome(state: .failed, app: "TextEdit", error: "Claude is busy right now. Try again in a minute."))
        #expect(rig.last?.text == "Claude is busy right now. Try again in a minute." && rig.last?.mood == .failed)
    }

    @Test func anErrorAfterActingSaysWhatWasDoneBefore() async {
        rig.show(fiveButtons)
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
        rig.show(fiveButtons)
        rig.show(fiveButtons, app: "Notes")
        rig.show(fiveButtons, app: "Mail")
        rig.llm.then(.calls(Tool.wait(1)), .calls(Tool.press(1)), .says("Done."))
        rig.desktop.during = { [rig] _ in rig.desktop.front = notes }   // what he presses in step 2 opens Notes
        async let running = rig.engine.run(task: "stay")
        await rig.eventually("waiting") { rig.clock.waits.contains(1) }
        rig.desktop.front = mail   // during step 1, which only looks, the user clicks into Mail
        rig.clock.advance(by: 1)
        let outcome = await running

        #expect(rig.desktop.reads == ["TextEdit", "TextEdit", "Notes"], "Mail was the user's doing and is never read")
        #expect(outcome.app == "Notes")
        #expect(rig.last?.project == "Notes")
    }

    @Test func anAppThatIsSlowToComeForwardStillGetsTheTask() async {
        let safari = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        rig.desktop.running = [rig.desktop.front!, safari]
        rig.desktop.opens = safari
        rig.desktop.opensAtOnce = false
        rig.show(fiveButtons)
        rig.show(fiveButtons, app: "Safari")
        rig.llm.then(.calls(Tool.open("Safari")), .calls(Tool.screenshot))
        let outcome = await rig.engine.run(task: "look something up")
        #expect(rig.desktop.reads == ["TextEdit", "Safari", "Safari"], "the app it was opened from does not take the task back")
        #expect(rig.desktop.front?.name == "Safari" && outcome.app == "Safari")
    }

    @Test func whenAnotherAppOpensInsteadThatOneGetsTheTask() async {
        // A launcher hands over to the app it starts.
        let launcher = HandsApp(name: "Launcher", pid: 2), game = HandsApp(name: "Game", pid: 3)
        rig.desktop.running = [rig.desktop.front!, launcher, game]
        rig.desktop.installed["Launcher"] = "/Applications/Test Launcher.app"
        rig.desktop.opens = launcher
        rig.show(fiveButtons)
        rig.show(fiveButtons, app: "Game")
        rig.llm.then(.calls(Tool.open("Launcher")), .says("Done."))
        rig.llm.before { [rig] n in await MainActor.run { if n == 1 { rig.desktop.opensAtOnce = false } } }
        rig.desktop.whileOpening = { [rig] in rig.desktop.front = game }
        #expect(await rig.engine.run(task: "start the game").app == "Game")
        #expect(rig.desktop.reads == ["TextEdit", "Game"])
    }

    @Test func aPasswordManagerIsNeverRead() async {
        rig.desktop.front = HandsApp(name: "1Password", bundleID: "com.1password.1password", pid: 5)
        rig.show(fiveButtons, app: "1Password")
        rig.llm.then(.says("I can't work in there."))
        _ = await rig.engine.run(task: "copy my password")
        #expect(rig.desktop.reads.isEmpty)
        #expect(rig.llm.text(1).contains("(none: this app shares no accessibility list, use the screenshot)"))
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

    @Test func afterTwoMinutesHeSaysWhichPermissionIsStillMissing() async {
        rig.desktop.granted = SetupState(accessibility: true, screen: false)
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("the checklist is up") { rig.clock.waits.contains(1.5) }
        rig.clock.advance(by: 121)
        #expect(await running.error == "Screen Recording is still off. If you just allowed it, quit and reopen Tishka, then ask again.")

        let other = Rig()
        other.desktop.granted = SetupState(accessibility: false, screen: true)
        async let second = other.engine.run(task: "do it")
        await other.eventually("the checklist is up") { other.clock.waits.contains(1.5) }
        other.clock.advance(by: 121)
        #expect(await second.error == "I still need Accessibility permission (System Settings → Privacy & Security → Accessibility).")
    }

    @Test func aScreenshotThatFailsSaysWhy() async {
        rig.desktop.shotFails = true
        let outcome = await rig.engine.run(task: "do it")
        #expect(outcome.error == "I couldn't take a picture of your screen.")

        // The permission goes away mid-task: the next screenshot says so and opens the right pane.
        let revoked = Rig()
        revoked.show(fiveButtons)
        revoked.llm.then(.calls(("screenshot", ["say": ""])))
        revoked.llm.before { [revoked] _ in
            await MainActor.run {
                revoked.desktop.shotFails = true
                revoked.desktop.granted.screen = false
            }
        }
        let second = await revoked.engine.run(task: "do it")
        #expect(second.error == "I can't see your screen: allow Screen Recording for Tishka (System Settings → Privacy & Security → Screen Recording).")
        #expect(revoked.desktop.requested == [SetupState(accessibility: true, screen: false)])
    }

    @Test func lookingAtTheScreenNeedsPermission() async {
        #expect(await rig.engine.screenshot() == Data([0xFF, 0xD8, 0xFF, 1]))
        #expect(rig.desktop.shots == [nil])
        rig.desktop.granted.screen = false
        #expect(await rig.engine.screenshot() == nil)
    }
}
