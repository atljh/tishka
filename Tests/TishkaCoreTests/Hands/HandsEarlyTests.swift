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
        #expect(await asks("make the best move") == 0, "the board has a question of its own")
    }

    /// The numbers of the elements are those of the last look: a dropped one must not end after the one that is used.
    @Test(arguments: ["another pause", "too old", "stopped"]) func aDroppedLookIsOverBeforeTheNextBegins(dropped: String) async {
        rig.llm.then(.says("No."))
        rig.desktop.holdsLook = true
        let first = Task { await rig.engine.early("close all the tabs", before: "") }
        await rig.eventually("he looks") { rig.desktop.looking == 1 }
        var second: Task<Void, Never>?
        switch dropped {
        case "another pause": second = Task { await rig.engine.early(words, before: "") }
        case "too old": rig.engine.forgetEarly("too old")
        default: rig.engine.stop()
        }
        for _ in 0..<50 { await Task.yield() }
        let task = Task { await rig.engine.run(task: dropped == "another pause" ? words : "close the first tab about dogs") }
        for _ in 0..<50 { await Task.yield() }
        #expect(rig.desktop.looking == 1 && rig.desktop.together == 1)
        rig.desktop.letGo()
        _ = await (first.value, second?.value, task.value)
        #expect(rig.desktop.together == 1 && rig.llm.requests.count == 1, "the dropped one asked nothing")
    }

    @Test func aPasswordManagerThatComesUpMeanwhileIsNotLookedAt() async {
        rig.desktop.holdsLook = true
        let early = Task { await rig.engine.early(words, before: "") }
        await rig.eventually("he looks") { rig.desktop.looking == 1 }
        rig.desktop.front = HandsApp(name: "1Password", bundleID: "com.1password.1password", pid: 12)
        rig.desktop.letGo()
        await early.value
        #expect(rig.llm.requests.isEmpty && rig.desktop.shots.isEmpty)
    }

    @Test func whatNobodyComesForIsForgotten() async {
        rig.llm.then(.hang)
        await rig.engine.early(words, before: "")
        await rig.eventually("he waits") { !rig.clock.waits.isEmpty }
        rig.clock.advance(by: HandsLimits.earlySeconds)
        await rig.eventually("it is dropped") { isDropped(rig) }
        #expect(rig.desktop.ended == 0, "a ring from before stays")
        await rig.engine.early(words, before: "")
        rig.engine.stop()
        #expect(isDropped(rig))
    }
}
