import Foundation
import Testing
@testable import TishkaCore

/// What the user says while he works, and their Stop: they come first, whatever he is at.
@MainActor @Suite(.timeLimit(.minutes(5))) struct HandsSteeringTests {
    @Test func whatIsSaidWhileTheModelThinksCountsFromTheNextStep() async {
        let rig = Rig()
        rig.show(fiveLinks)
        rig.llm.then(.calls(Tool.press(1)), .calls(Tool.press(2)), .says("Done."))
        rig.llm.before { n in
            if n == 1 { await MainActor.run { #expect(rig.engine.hear(" no, the\nnext one ")) } }
        }
        let outcome = await rig.engine.run(task: "press the first one")
        #expect(rig.desktop.inputs == [.pressElement(2)], "the reply was thought out without it")
        #expect(!rig.llm.text(1).contains("the user has said"))
        for step in 2...3 {
            #expect(rig.llm.text(step).hasPrefix("Task: press the first one\nSince then the user has said, newest last:\n- \"no, the next one\"\n\n"))
        }
        #expect(rig.statuses.contains("Got it"))
        #expect(outcome.state == .done && outcome.added == ["no, the next one"] && !outcome.halted)
    }

    @Test func theModelIsNotWaitedForOnceTheUserHasSaidMore() async {
        let rig = Rig()
        rig.show(fiveLinks)
        rig.llm.then(.hang, .says("Done."))
        async let outcome = rig.engine.run(task: "press the first one")
        await rig.eventually("thinking") { rig.llm.requests.count == 1 }
        #expect(rig.engine.hear("leave it") && rig.engine.hear("or no, the last one"))
        #expect(await outcome.added == ["leave it", "or no, the last one"])
        #expect(rig.llm.text(2).contains("- \"leave it\"\n- \"or no, the last one\"\n"))
    }

    @Test func whatIsSaidDuringAnActionStopsTheRestOfTheReply() async {
        let rig = Rig()
        rig.show(fiveLinks)
        rig.llm.then(.calls(Tool.press(1), Tool.press(2)), .calls(Tool.press(3)), .says("Done."))
        rig.desktop.during = { if $0 == .pressElement(1) { _ = rig.engine.hear("now the third") } }
        _ = await rig.engine.run(task: "press the first two")
        #expect(rig.desktop.inputs == [.pressElement(1), .pressElement(3)])
        #expect(rig.llm.text(2).contains("1. pressed link \"Item 1\"\n1. the user said something more, so nothing more of your reply ran: look again first"))
    }

    @Test func aQuestionIsTakenBackOnceTheUserHasSaidMore() async {
        let rig = Rig(), island = rig.onIsland()
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.llm.then(.calls(Tool.press(1), Tool.press(2)), .says("Added her."))
        async let outcome = rig.engine.run(task: "send it")
        await rig.eventually("asked") { island.snapshot.question != nil }
        #expect(rig.engine.hear("and add Marina first"))
        #expect(await outcome.state == .done)
        #expect(rig.desktop.inputs.isEmpty && island.snapshot.question == nil)
        #expect(rig.llm.text(2).contains("failed (the user said something more; look again first)"))
        #expect(!rig.llm.text(2).contains("said no"))
    }

    /// Said beside the no: the answer is a no, and the rest is for the next step.
    @Test func aNoAndWhatToDoInstead() async {
        let rig = Rig()
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.onQuestion = {
            rig.engine.answer($0.id, approved: false)
            _ = rig.engine.hear("no, to Ivan")
        }
        rig.llm.then(.calls(Tool.press(1)), .says("Changed it."))
        _ = await rig.engine.run(task: "send it to Ana")
        #expect(rig.desktop.inputs.isEmpty)
        #expect(rig.llm.text(2).contains("- \"no, to Ivan\"") && rig.llm.text(2).contains("the user said no; do not try it another way"))
    }

    /// What takes long was begun without the words. What his hands are at ends with whatever the user's own do as well.
    @Test(arguments: ["wait", "hold_key", "type"], [false, true]) func whatTakesLongIsCutShort(tool: String, byHand: Bool) async {
        let rig = Rig(), looks = tool == "wait"
        let call: JSONValue = switch tool {
        case "wait": ["seconds": 20, "say": ""]
        case "type": ["text": "a long letter", "say": ""]
        default: ["keys": "down", "seconds": 60, "say": ""]
        }
        rig.answers = [true]   // a held key asks
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", value: "")
        rig.desktop.during = { [rig] _ in try await rig.clock.sleep(until: rig.clock.now.addingTimeInterval(20)) }
        rig.llm.then(.calls((tool, call)), .says("Done."))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("at it") { rig.clock.waits.contains(20) }
        if byHand { rig.desktop.user.acts += 1 } else { #expect(rig.engine.hear("no, the other one")) }
        if byHand, looks {
            #expect(rig.clock.waits.contains(20), "they may well do something while he waits for a page")
            rig.clock.advance(by: 20)
        }
        let outcome = await running
        let why = byHand ? "the user clicked or typed" : "the user said something more"
        #expect(rig.llm.text(2).contains("failed (\(why), so it was cut short; look again first)") == !(byHand && looks))
        #expect(rig.desktop.inputs.isEmpty && outcome.actions.contains { $0.hasSuffix("(cut short)") } == !looks, "\(outcome.actions)")
    }

    /// A press that was made is reported as made, whatever comes in the same moment.
    @Test func aPressIsNotTakenBack() async {
        let rig = Rig()
        rig.show(fiveLinks)
        rig.desktop.during = { _ in
            rig.desktop.user.acts += 1
            _ = rig.engine.hear("no, the other one")
        }
        rig.llm.then(.calls(Tool.press(1)), .says("Done."))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.inputs == [.pressElement(1)] && rig.llm.text(2).contains("1. pressed link \"Item 1\""))
    }

    /// "Got it" in its place would hide what he is waiting for.
    @Test func theListOfPermissionsStaysWhateverIsSaid() async {
        let rig = Rig(), island = rig.onIsland()
        rig.show(fiveLinks)
        rig.desktop.granted = SetupState(accessibility: false, screen: true)
        rig.llm.then(.says("Done."))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("the list") { island.snapshot.question != nil }
        #expect(rig.engine.hear("in Mail"))
        #expect(island.snapshot.question?.kind == .setup(SetupState(accessibility: false, screen: true)))
        rig.desktop.granted = SetupState(accessibility: true, screen: true)
        rig.clock.advance(by: HandsLimits.permissionPoll)
        _ = await running
        #expect(rig.llm.text(1).contains("- \"in Mail\""))
    }

    @Test func wordsAreForHimOnlyWhileAModelIsAtATask() async {
        let rig = Rig()
        rig.show(fiveLinks)
        #expect(!rig.engine.hear("faster"))
        // The user's own command, and a task that takes no model: over in a moment, and nobody would read it.
        rig.desktop.during = { _ in #expect(!rig.engine.hear("faster")) }
        #expect(await rig.tell("scroll down") == "Done.")
        _ = await rig.engine.run(task: "scroll down")
        #expect(rig.desktop.inputs.count == 2)
        rig.llm.before { _ in
            await MainActor.run {
                #expect(!rig.engine.hear("  \n"))
                rig.engine.stop()
                #expect(!rig.engine.hear("faster"), "he is stopping")
            }
        }
        #expect(await rig.engine.run(task: "press the first one").added.isEmpty)
    }

    /// The user's Stop and a dark screen are the end of more than the task; running out of time is not.
    @Test func aStopIsPassedOnHoweverFarHeWas() async {
        for away in [false, true] {
            let thinking = Rig()
            thinking.llm.then(.hang)
            thinking.llm.before { _ in await thinking.engine.stop(away: away) }
            #expect(await thinking.engine.run(task: "write a note").halted)
            thinking.llm.before { _ in }
            #expect(await !thinking.engine.run(task: "write a note").halted, "that was the last time")

            let asking = Rig()   // a Mac command, which is no task
            asking.onQuestion = { _ in asking.engine.stop(away: away) }
            #expect(await asking.engine.run(task: "empty the trash").halted && asking.mac.calls.isEmpty)
        }
        let late = Rig()
        late.llm.then(.hang)
        async let outcome = late.engine.run(task: "write a note")
        await late.eventually("thinking") { late.llm.requests.count == 1 }
        late.clock.advance(by: HandsLimits.taskSeconds)
        #expect(await !outcome.halted)
    }

    /// The task is a model's sentence, and a page can choose it: the check hears what the user themselves have said.
    @Test func theQuickCheckHearsTheUsersOwnWords() async {
        let rig = Rig()
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", value: "")
        rig.llm.then(.hang, .calls(Tool.key("Return")))
        rig.llm.before { n in if n == 1 { await MainActor.run { _ = rig.engine.hear("in \"Mail\"") } } }
        _ = await rig.engine.run(task: "Find Ana's letter", asked: "where is that letter from Ana?")
        let checks = rig.llm.quickChecks.compactMap { request -> String? in
            guard case .user(let parts)? = request.messages.first, case .text(let text)? = parts.first else { return nil }
            return text
        }
        #expect(checks.count == 1)
        #expect(checks.first?.contains(#"The user's own words: "where is that letter from Ana?\nin \"Mail\"""# + "\nTask: Find Ana's letter\n") == true, "\(checks)")
    }
}
