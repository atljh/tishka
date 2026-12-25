import Foundation
import Testing
@testable import TishkaCore

/// The hands on the real island: whatever they put up there leaves it again, and an answer or a stop may come at any moment.
@MainActor @Suite(.timeLimit(.minutes(5))) struct HandsIslandTests {
    enum End: CaseIterable { case allow, cancel, silence, stop, dark }

    /// Ends whatever waits for him.
    private func end(_ rig: Rig, _ island: Island, _ how: End) {
        switch how {
        case .allow:
            rig.clock.advance(by: 1)   // Allow counts from the moment the question can have been read
            island.handle(.answer(true))
        case .cancel: island.handle(.answer(false))
        case .silence: rig.clock.advance(by: HandsLimits.setupSeconds + 1)   // longer than any question waits as well
        case .stop: rig.engine.stop()
        case .dark: rig.engine.stop(away: true)
        }
    }

    @Test(arguments: End.allCases) func aQuestionLeavesTheIslandHoweverItEnds(_ how: End) async {
        let task = Rig(), taskIsland = task.onIsland()
        task.show([button(1, "Send")] + fiveLinks.dropFirst())
        task.llm.then(.calls(Tool.press(1)))
        async let outcome = task.engine.run(task: "send it")
        await task.eventually("asked") { taskIsland.snapshot.question?.text == "Click “Send” in TextEdit?" }
        end(task, taskIsland, how)
        #expect(await outcome.state == (how == .stop || how == .dark ? .stopped : .done))
        #expect(task.desktop.inputs == (how == .allow ? [.pressElement(1)] : []))
        #expect(taskIsland.snapshot.question == nil && taskIsland.snapshot.work == nil && !task.engine.isBusy)

        // An instant command says nothing on the island but its question.
        for (said, yes) in [("empty the trash", "Trash emptied."), ("open /nowhere/x.command", "Opened /nowhere/x.command."), ("press cmd+q", "Done.")] {
            let rig = Rig(), island = rig.onIsland()
            async let reply = rig.tell(said)
            await rig.eventually("asked") { island.snapshot.question != nil }
            end(rig, island, how)
            #expect((await reply == yes) == (how == .allow), "\(said)")
            #expect(island.snapshot.question == nil && island.snapshot.work == nil && island.snapshot.tiles.isEmpty, "\(said)")
        }
    }

    @Test(arguments: End.allCases) func theChecklistLeavesTheIslandToo(_ how: End) async {
        for said in ["scroll down", "find my invoices"] {
            let rig = Rig(), island = rig.onIsland()
            rig.desktop.granted = SetupState(accessibility: false, screen: said != "scroll down")
            async let ended: Void = {
                if said == "scroll down" { _ = await rig.tell(said) } else { _ = await rig.engine.run(task: said) }
            }()
            await rig.eventually("the checklist is up, and polled") { island.snapshot.question != nil && rig.clock.waits.contains(1.5) }
            if how == .allow || how == .cancel {   // it has no answer: granting is what ends it
                rig.desktop.granted.accessibility = true
                rig.clock.advance(by: 1.5)
            } else {
                end(rig, island, how)
            }
            await ended
            #expect(island.snapshot.question == nil && island.snapshot.work == nil, "\(said)")
        }
    }

    /// The island is told something, and the answer to that is Stop, before the call has even returned.
    @Test func aStopFromInsideAnyEventEndsTheTask() async {
        func script(_ rig: Rig) {
            rig.show([button(1, "Send")] + fiveLinks.dropFirst())
            rig.answers = [true]
            rig.llm.then(.calls(Tool.press(2), Tool.press(1), text: "Sending"), .calls(Tool.press(3)))
        }
        let whole = Rig()
        script(whole)
        var moments = 0
        whole.during = { moments += 1 }
        #expect(await whole.engine.run(task: "send it").state == .done)
        #expect(moments > 10 && whole.desktop.inputs.count == 3)

        for moment in 1...moments {
            let rig = Rig()
            script(rig)
            var count = 0, before = 0
            rig.during = { [unowned rig] in
                count += 1
                guard count == moment else { return }
                before = rig.desktop.inputs.count
                rig.engine.stop()
            }
            let outcome = await rig.engine.run(task: "send it")
            // The last three are the end itself: the model says that it is done, the work goes away, the last word is up.
            #expect(outcome.state == (moment > moments - 3 ? .done : .stopped), "moment \(moment)")
            #expect(rig.desktop.inputs.count == before, "nothing is pressed after a stop (moment \(moment))")
            #expect(!rig.engine.isBusy && rig.works.last == .some(nil) && rig.desktop.ended == 1)
            if moment == 1 { #expect(count == 3, "not even “On it”, only the end") }
        }
    }

    @Test func anAnswerOrAStopWithNothingWaitingDoesNothing() async {
        #expect(!Rig().engine.answer("nope", approved: true))
        let rig = Rig()
        rig.engine.stop()
        rig.engine.stop(away: true)
        #expect(rig.events.isEmpty && rig.works.isEmpty)
        #expect(await rig.tell("next tab") == "Done.", "and it does not stop what comes later")
    }

    // MARK: - Nobody is there

    @Test(.timeLimit(.minutes(1))) func aDarkOrLockedScreenEndsATaskWithoutBlamingHim() async {
        let rig = Rig(), island = rig.onIsland()
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "long")
        await rig.eventually("thinking") { rig.llm.requests.count == 1 }
        rig.engine.stop(away: true)
        #expect(await running.notes == ["I stopped because the screen locked or went dark."])
        #expect(rig.last?.interrupted == true && rig.last?.text == "I stopped because the screen locked or went dark.")
        #expect(island.snapshot.work == nil && rig.desktop.ended == 1)
    }
}
