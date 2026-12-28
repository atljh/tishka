import Foundation
import Testing
@testable import TishkaCore

/// What he asks the model while the user is still talking.
@Suite @MainActor struct HandsEarlyTests {
    let rig = Rig()
    let words = "close all the tabs about cats"

    init() { rig.show(fiveLinks) }

    private func isDropped(_ rig: Rig) -> Bool { rig.engine.early == nil }

    @Test func theAnswerIsThereWhenTheSentenceEnds() async {
        rig.llm.then(.calls(Tool.press(1)))
        await rig.engine.early(words, before: "")
        await rig.eventually("he asks") { rig.llm.requests.count == 1 }
        #expect(rig.desktop.inputs.isEmpty && rig.events.isEmpty && rig.works.isEmpty, "he only looks")
        // The recogniser puts its capitals and its full stop only at the end.
        _ = await rig.engine.run(task: "Close all the tabs, about cats.")
        #expect(rig.llm.requests.count == 2 && rig.desktop.inputs == [.pressElement(1)], "the first step and the one after it")
        #expect(rig.llm.text(1).contains("Task: close all") && rig.llm.text(2).contains("Task: Close all"))
        #expect(isDropped(rig))
    }

    /// The gate judges what is there when he acts, and not what was there when the model was asked.
    @Test func whatItAsksForGoesThroughTheGate() async {
        rig.show([button(1, "Delete all")] + fiveLinks.dropFirst())
        rig.llm.then(.calls(Tool.press(1)))
        await rig.engine.early(words, before: "")
        _ = await rig.engine.run(task: words)
        #expect(rig.questions.count == 1 && rig.desktop.inputs.isEmpty)
    }

    @Test func aSentenceThatGoesOnIsAskedAnew() async {
        rig.llm.then(.calls(Tool.press(1)), .says("No."))
        await rig.engine.early(words, before: "")
        await rig.eventually("he asks") { rig.llm.requests.count == 1 }
        _ = await rig.engine.run(task: words + " but not the first one")
        #expect(rig.llm.requests.count == 2 && rig.desktop.inputs.isEmpty && rig.llm.text(2).contains("but not the first one"))
    }

    @Test func anotherScreenIsAskedAboutAnew() async {
        for change in 0..<3 {
            let rig = Rig()
            rig.show(fiveLinks)
            rig.llm.then(.calls(Tool.press(1)), .says("No."))
            await rig.engine.early(words, before: "")
            await rig.eventually("he asks") { rig.llm.requests.count == 1 }
            switch change {
            case 0: rig.show([button(1, "Another")] + fiveLinks.dropFirst())
            case 1:
                rig.desktop.front = HandsApp(name: "Notes", bundleID: "com.apple.Notes", pid: 11)
                rig.show(fiveLinks, app: "Notes")
            default: rig.desktop.screenSize = CGSize(width: 3000, height: 1700)
            }
            _ = await rig.engine.run(task: words)
            #expect(rig.llm.requests.count == 2 && rig.desktop.inputs.isEmpty, "\(change)")
        }
    }

    @Test func aFailedOneIsAskedAgain() async {
        rig.llm.then(.fail(LLMError(kind: .overloaded, provider: .claude, message: "busy")), .calls(Tool.press(1)))
        await rig.engine.early(words, before: "")
        let outcome = await rig.engine.run(task: words)
        #expect(outcome.state == .done && rig.desktop.inputs == [.pressElement(1)] && rig.llm.requests.count == 3)
    }

    @Test func nothingIsSentThatMayNotBeOrNeedNotBe() async {
        func asks(_ text: String, _ prepare: (Rig) -> Void = { _ in }) async -> Int {
            let rig = Rig()
            rig.show(fiveLinks)
            prepare(rig)
            await rig.engine.early(text, before: "")
            for _ in 0..<20 { await Task.yield() }
            return rig.llm.requests.count
        }
        #expect(await asks(words) == 1)
        #expect(await asks(words) { $0.desktop.front = HandsApp(name: "1Password", bundleID: "com.1password.1password", pid: 12); $0.show(fiveLinks, app: "1Password") } == 0)
        #expect(await asks(words) { $0.desktop.granted.screen = false } == 0)
        #expect(await asks(words) { $0.desktop.granted.accessibility = false } == 0)
        #expect(await asks(words) { $0.show([button(1, "Blue")]) } == 0, "the picture counts there")
        #expect(await asks(words) { $0.engine.absence(.locked, true) } == 0)
        #expect(await asks(words) { $0.llm.can(.local) } == 0)
        #expect(await asks("press Save") == 0, "that takes no model")
        #expect(await asks("lock the screen") == 0)
    }

    @Test func whatNobodyComesForIsForgotten() async {
        rig.llm.then(.hang)
        await rig.engine.early(words, before: "")
        await rig.eventually("he waits") { !rig.clock.waits.isEmpty }
        rig.clock.advance(by: HandsLimits.earlySeconds)
        await rig.eventually("it is dropped, and what he woke sleeps again") { isDropped(rig) && rig.desktop.ended == 1 }
        await rig.engine.early(words, before: "")
        rig.engine.stop()
        #expect(isDropped(rig))
    }
}
