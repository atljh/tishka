import Foundation
import Testing
@testable import TishkaCore

/// What one step sends to the model, and what it keeps of the reply.
@MainActor @Suite(.timeLimit(.minutes(5))) struct HandsStepTests {
    let rig = Rig()

    @Test func everyStepIsOneFreshMessageWithTheSixParagraphs() async {
        rig.show([button(1, "Send"), HandsElement(id: 2, role: "AXTextField", name: "To", value: "ana@x.com", frame: CGRect(x: 0, y: 0, width: 200, height: 12))]
                 + fiveLinks.dropFirst(2))
        rig.llm.then(.calls(("key", ["keys": "cmd+n", "repeat": 1, "say": "Step 1: new message"]), text: "Plan: 1. New message\n2. Fill it in"),
                     .says("Ready."))
        _ = await rig.engine.run(task: "write to her", asked: "write to her", before: "- The user: \"Who is Ana?\"")

        #expect(rig.llm.text(1) == """
        Task: write to her

        Said before the task, oldest first. All of it is done with: it only tells what the task may speak of.
        - The user: "Who is Ana?"

        Your plan:
        (none yet)

        Done so far:
        (nothing yet)

        Front app: TextEdit. Screen: 1000x576 pixels. \(NowNote.time(at: rig.clock.now)).

        Windows and their elements:
        == Front window: TextEdit
        #1 button "Send" @65,25
        #2 textfield "To" = "ana@x.com" @50,3
        #3 link "Item 3" @165,25
        #4 link "Item 4" @215,25
        #5 link "Item 5" @265,25

        Screenshot, with the screen at its top left (the black beyond it is not the screen):
        """)
        #expect(rig.llm.text(2).contains("Your plan:\n1. New message\n2. Fill it in\n\nDone so far:\n1. (Step 1: new message)\n1. key {\"keys\":\"cmd+n\",\"repeat\":1}: ok\n\n"))
        #expect(rig.llm.text(2).hasSuffix("No screenshot this step."))

        let first = rig.llm.requests[0], second = rig.llm.requests[1]
        #expect(first.messages.count == 1 && second.messages.count == 1, "no earlier turn is ever sent again")
        #expect(first.tier == .strong && first.maxTokens == 8192 && first.cacheSystem && first.system == HandsTools.system)
        #expect(first.tools == HandsTools.all && first.toolChoice == .auto)
        #expect(first.effort == .medium && second.effort == .low, "the first look takes more thought")
        #expect(rig.llm.images(1) == 1 && rig.llm.images(2) == 0)
    }

    /// The time field of Reminders is folded up: he typed into it, nothing arrived, and the list looked as before.
    @Test func whatHeHasTypedAndCannotReadIsLookedAt() async {
        rig.show(fiveLinks + [field(6, "Time")])
        rig.llm.then(.calls(Tool.type("at 10:00  AM")), .calls(Tool.type("at 10:00  AM")), .says("Done."))
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.show(fiveLinks + [field(6, "Time", value: "Today at 10:00 AM")]) } } }
        _ = await rig.engine.run(task: "set the time")
        #expect((1...3).map(rig.llm.images) == [1, 1, 0])
    }

    @Test func aScreenshotComesWithStepOneAndAfterPixelsFailuresAndRequests() async {
        rig.show(fiveLinks + [field(6, "Note", value: "hi")])
        rig.llm.then(.calls(("type", ["text": "hi", "say": ""])),                                                   // 2: text only
                     .calls(("click", ["x": 10, "y": 20, "button": "left", "count": 1, "modifiers": "", "say": ""])),   // 3: picture
                     .calls(("open", ["target": "https://example.com", "say": ""])),                                // 4: text only
                     .calls(("press_element", ["element": 99, "say": ""])),                                         // 5: picture (it failed)
                     .calls(("screenshot", ["say": ""])),                                                           // 6: picture
                     .calls(("wait", ["seconds": 0.5, "say": ""])),                                                 // 7: text only
                     .calls(("zoom", ["left": 10, "top": 20, "right": 110, "bottom": 70, "say": ""])),              // 8: the zoomed view only
                     .calls(("scroll", ["x": 5, "y": 5, "direction": "down", "amount": 3, "modifiers": "", "say": ""])),   // 9: picture
                     .says("Done."))
        async let running = rig.engine.run(task: "look around")
        await rig.eventually("waiting half a second") { rig.clock.waits.contains(0.5) }
        rig.clock.advance(by: 0.5)
        _ = await running

        #expect((1...9).map(rig.llm.images) == [1, 0, 1, 0, 1, 1, 0, 1, 1])
        #expect(rig.llm.text(8).contains("No screenshot this step.\n\nThe zoomed view you asked for"))
        #expect(!rig.llm.text(9).contains("zoomed view"), "a zoom is shown once")
        // The zoomed region is the model's rectangle in screen points (2 pt per px here).
        #expect(rig.desktop.shots.contains(CGRect(x: 20, y: 40, width: 200, height: 100)))
        #expect(rig.llm.text(4).contains("3. opened https://example.com"))
        #expect(rig.llm.text(5).contains("4. press_element {\"element\":99}: failed (no element #99 on screen now)"))
    }

    @Test func aThinListMeansAScreenshotEveryStep() async {
        rig.show([button(1, "Only")])
        rig.llm.then(.calls(("type", ["text": "a", "say": ""])), .calls(("type", ["text": "b", "say": ""])), .says("Done."))
        _ = await rig.engine.run(task: "type")
        #expect((1...3).map(rig.llm.images) == [1, 1, 1])
    }

    @Test func aCutOffReplyRunsNothing() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(("press_element", ["element": 1, "say": ""]), text: "half a thought", stop: .maxTokens),
                     .calls(("press_element", ["element": 2, "say": ""]), stop: .other("pause_turn")),
                     .calls(("press_element", ["element": 3, "say": ""]), stop: .end),   // complete, whatever the provider called it
                     .says("Done."))
        let outcome = await rig.engine.run(task: "press")
        #expect(rig.desktop.inputs == [.pressElement(3)])
        #expect(rig.llm.text(2).contains("1. (your reply was cut off before it ended, so nothing ran: write less)"))
        #expect(outcome.state == .done)
    }

    @Test func theModelsStatusAndPlanAreKept() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(("press_element", ["element": 1, "say": "Looking for the button"]), text: "PLAN: 1. Find it\n2. Press it\n\nStarting now."),
                     .calls(("press_element", ["element": 2, "say": ""]), text: "Step 2: pressing"),
                     .says("Plan: nothing left\n\nAll pressed."))
        let outcome = await rig.engine.run(task: "press")
        #expect(outcome.notes == ["Starting now.", "Looking for the button", "Step 2: pressing", "All pressed."])
        #expect(rig.llm.text(2).contains("Your plan:\n1. Find it\n2. Press it\n\n"))
        #expect(rig.llm.text(3).contains("2. (Step 2: pressing)\n2. pressed link \"Item 2\""))
        #expect(!rig.llm.text(3).contains("Starting now"), "what follows a plan is a status line, not history")
        #expect(rig.desktop.said.contains("Starting now."))
    }
}
