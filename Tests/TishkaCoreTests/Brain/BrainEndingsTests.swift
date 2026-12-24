import Foundation
import Testing
@testable import TishkaCore

/// However a turn ends, it ends: the island is told, `isBusy` clears, `onEnd` runs once.
@Suite @MainActor struct BrainEndingsTests {
    private let rateLimited = LLMError(kind: .rateLimited, provider: .claude, status: 429, message: "I've hit the rate limit. Try me again in a minute.")
    private let record = "hands, asked for \"send the draft\": done. looked at the screen. Steps that ran: Opening Mail"

    private func ended(_ chat: Chat) -> Bool {
        !chat.brain.isBusy && chat.screen.events.last == .ended && chat.screen.events.filter { $0 == .ended }.count == 1
    }

    // MARK: Refusal

    @Test func aRefusalIsSaidOnItsOwnLineAndLeavesNoTrace() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Here is how", stop: .refusal), .says("Hello again.")]))
        #expect(await chat.say("something he will not do") == 1)
        #expect(chat.screen.reply == "Here is how\nI'd rather not get into that one.")
        #expect(ended(chat))
        // Not in the history: a declined request that stays there gets the next ones declined too.
        #expect(chat.brain.memory.history.isEmpty)
        await chat.say("hello")
        #expect(chat.llm.requests.last?.messages == [.user(chat.turn("hello"))])
    }

    @Test func aRefusalAfterHisHandsActedIsRemembered() async throws {
        for (opening, remembered) in [("", "(something broke before I could answer)"), ("Opening Mail.", "Opening Mail.")] {
            let chat = try Chat(ScriptedLLM(.claude, [.calls(opening, useComputer("send the draft")), .says("", stop: .refusal)]))
            chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
            #expect(await chat.say("send it") == 1)
            #expect(chat.screen.reply == (opening.isEmpty ? "" : opening + "\n") + "I'd rather not get into that one.")
            // Forgotten, he would deny it and do it twice. The refusal sentence is the app's, not his.
            #expect(chat.brain.memory.history == [.user(chat.turn("send it") + "\n\n<what_ran>\n\(record)\n</what_ran>"), .assistant(remembered)])
            #expect(chat.brain.memory.ran == [record])
        }
    }

    // MARK: Failure

    @Test func aFailureBeforeAnythingIsSaidKeepsTheUsersWords() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.fail(rateLimited), .says("Now I can.")]))
        #expect(await chat.say("who is working?") == 1)
        #expect(chat.screen.events == [.heard("who is working?"), .began, .text("I've hit the rate limit. Try me again in a minute."), .ended])
        #expect(ended(chat))
        // "Try again" means something: the question is still there. The error sentence is the app's, not his.
        await chat.say("try again")
        #expect(chat.llm.requests.last?.messages == [
            .user(chat.turn("who is working?") + "\n\n<what_ran>\nnothing\n</what_ran>"),
            .assistant("(something broke before I could answer)"),
            .user(chat.turn("try again")),
        ])
    }

    @Test func aFailureMidTurnKeepsWhatWasSaidAndDone() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft")), .fail(rateLimited)]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
        #expect(await chat.say("send my draft") == 1)
        #expect(chat.screen.reply == "Opening Mail.\nI've hit the rate limit. Try me again in a minute.")
        #expect(ended(chat))
        #expect(chat.brain.memory.history == [.user(chat.turn("send my draft") + "\n\n<what_ran>\n\(record)\n</what_ran>"), .assistant("Opening Mail.")])
    }

    @Test func aRequestThatWasTooLongStartsHimAfresh() async throws {
        let tooLong = LLMError(kind: .tooLong, provider: .claude, status: 413, message: "That is too much for me to take in at once.")
        let chat = try Chat(ScriptedLLM(.claude, [.says("One."), .fail(tooLong), .says("Three.")]))
        await chat.say("first")
        #expect(await chat.say("second") == 1)
        #expect(chat.screen.reply == "That is too much for me to take in at once.")
        await chat.say("third")
        #expect(chat.llm.requests.last?.messages == [.user(chat.turn("third"))])
    }

    @Test func aRequestThatGrewTooLongKeepsOnlyWhatHisHandsDid() async throws {
        let tooLong = LLMError(kind: .tooLong, provider: .local, status: 400, message: "That is too much for me to take in at once.")
        let chat = try Chat(ScriptedLLM(.claude, [.says("One."), .calls("Opening Mail.", useComputer("send the draft")), .fail(tooLong)]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
        await chat.say("first")
        #expect(await chat.say("send it") == 1)
        // The conversation that did not fit is gone. What he did is not: he would deny it and do it twice.
        #expect(chat.brain.memory.history == [.user(chat.turn("send it") + "\n\n<what_ran>\n\(record)\n</what_ran>"), .assistant("Opening Mail.")])
    }

    @Test func anUnknownFailureGetsAPlainSentence() async throws {
        struct Odd: Error {}
        let chat = try Chat(ScriptedLLM(.claude, [.fail(Odd())]))
        #expect(await chat.say("hello") == 1)
        #expect(chat.screen.reply == "Something went wrong. The log has the details.")
        #expect(ended(chat))
    }

    @Test func aFailureInAWholeReplyModelEndsTheSameWay() async throws {
        let unreachable = LLMError(kind: .unreachable, provider: .local, message: "I can't reach your local model at http://localhost:11434/v1/. Is Ollama or LM Studio running?")
        let chat = try Chat(ScriptedLLM(.local, [.calls("On it.", useComputer("send the draft")), .fail(unreachable)]))
        #expect(await chat.say("send my draft") == 1)
        #expect(chat.screen.reply == "On it.\n" + unreachable.message)
        #expect(ended(chat))
    }

    // MARK: Cancellation

    @Test func cancellingWhileTheModelThinksEndsTheTurnQuietly() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang, .says("Hello.")]))
        let ends = chat.begin("hello")
        await chat.until { chat.llm.requests.count == 1 }
        chat.brain.cancel()
        await chat.until { ends.count > 0 }
        await chat.settle()
        #expect(ends.count == 1)
        #expect(chat.screen.events == [.heard("hello"), .began, .ended])
        #expect(ended(chat))
        #expect(chat.hands?.stops == 0)   // his hands were not at work: nothing to stop
        #expect(chat.brain.memory.history.isEmpty)
        // And he is ready for the next message.
        #expect(await chat.say("hello again") == 1)
        #expect(chat.screen.reply == "Hello.")
    }

    @Test func aStopAlsoEndsTheCallsThatWereStillToCome() async throws {
        let chat = try Chat(ScriptedLLM(.gemini, [.calls("", useComputer("send the draft"), useComputer("empty the trash", id: "call-2"))]))
        let hands = try #require(chat.hands)
        hands.waitsForStop = true
        let ends = chat.begin("send my draft, then empty the trash")
        await chat.until { hands.tasks.count == 1 }
        chat.brain.cancel()
        await chat.until { ends.count > 0 }
        await chat.settle()
        #expect(hands.tasks == ["send the draft"])
        #expect(hands.stops == 1 && ends.count == 1 && ended(chat))
    }

    @Test func cancellingWhileHisHandsWorkStopsThemAndKeepsTheRecord() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft"))]))
        let hands = try #require(chat.hands)
        hands.waitsForStop = true
        let ends = chat.begin("send my draft")
        await chat.until { hands.tasks.count == 1 }
        #expect(chat.brain.isBusy && ends.count == 0)
        chat.brain.cancel()
        await chat.until { ends.count > 0 }
        await chat.settle()
        #expect(hands.stops == 1)
        #expect(ends.count == 1 && ended(chat))
        #expect(chat.llm.requests.count == 1)   // no round after a cancel
        // Forgotten, he would deny it and do it twice.
        #expect(chat.brain.memory.history == [
            .user(chat.turn("send my draft") + "\n\n<what_ran>\nhands, asked for \"send the draft\": stopped. looked at the screen. Steps that ran: Opening Mail\n</what_ran>"),
            .assistant("Opening Mail."),
        ])
    }

    @Test func cancellingAfterPartOfAnAnswerKeepsThatPart() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Looking.", lookAtScreen()), .hang]))
        let ends = chat.begin("what's on my screen?")
        await chat.until { chat.llm.requests.count == 2 }
        chat.brain.cancel()
        await chat.until { ends.count > 0 }
        #expect(chat.brain.memory.history.last == .assistant("Looking."))
        #expect(chat.brain.memory.ran == ["looked at the screen"])
    }

    @Test func cancellingWithNoTurnDoesNothing() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Hello.")]))
        chat.brain.cancel()
        #expect(chat.hands?.stops == 0)
        #expect(await chat.say("hello") == 1)
        chat.brain.cancel()
        #expect(chat.screen.reply == "Hello." && ended(chat))
    }

    // MARK: A message right after a stop

    @Test func aMessageRightAfterAStopIsAnsweredOnceTheStoppedTurnHasEnded() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang, .says("Second answer.")]))
        let first = chat.begin("first")
        await chat.until { chat.llm.requests.count == 1 }
        chat.brain.cancel()
        // The stopped turn has not unwound yet: whoever replaces a turn does not wait for it.
        let second = chat.begin("second")
        #expect(chat.brain.isBusy && first.count == 0)
        await chat.until { second.count > 0 }
        await chat.settle()
        #expect(first.count == 1 && second.count == 1 && !chat.brain.isBusy)
        #expect(chat.screen.events == [.heard("first"), .began, .ended, .heard("second"), .began, .text("Second answer."), .ended])
    }

    @Test func onlyAStoppedTurnGivesWay() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang, .says("Second answer.")]))
        chat.begin("first")
        await chat.until { chat.llm.requests.count == 1 }
        chat.brain.cancel()
        // The second waits for the first to unwind, and is a turn like any other: the third is refused.
        let second = chat.begin("second"), third = chat.begin("third")
        await chat.until { second.count > 0 && third.count > 0 }
        await chat.settle()
        #expect(second.count == 1 && third.count == 1)
        #expect(chat.screen.notices == ["Still thinking about the last one."])
        #expect(chat.screen.reply == "Second answer.")
    }

    @Test func theTurnThatWaitedCanBeStoppedLikeAnyOther() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang, .hang]))
        let first = chat.begin("first")
        await chat.until { chat.llm.requests.count == 1 }
        chat.brain.cancel()
        let second = chat.begin("second")
        await chat.until { chat.llm.requests.count == 2 }
        // The stopped turn is over, and the one that took its place still counts.
        #expect(first.count == 1 && chat.brain.isBusy)
        chat.begin("third")
        #expect(chat.screen.notices == ["Still thinking about the last one."])
        chat.brain.cancel()
        await chat.until { second.count > 0 }
        #expect(second.count == 1 && !chat.brain.isBusy && chat.llm.requests.count == 2)
    }

    @Test func aMessageStoppedWhileItWaitedDoesNothing() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang]))
        chat.hands?.commands = ["lock the screen": "Locked."]
        let first = chat.begin("first")
        await chat.until { chat.llm.requests.count == 1 }
        chat.brain.cancel()
        let second = chat.begin("lock the screen")
        chat.brain.cancel()
        await chat.until { second.count > 0 }
        await chat.settle()
        #expect(first.count == 1 && second.count == 1 && !chat.brain.isBusy)
        #expect(chat.hands?.instants == ["first"])   // not even a command of his hands
        #expect(chat.screen.events == [.heard("first"), .began, .ended, .heard("lock the screen"), .began, .ended])
    }

    @Test func aReplyThatArrivesAfterTheCancelStartsNothing() async throws {
        let call = LLMReply(turn: LLMAssistantTurn(text: "Sending it.", toolCalls: [useComputer("send the draft")]), stop: .toolUse)
        for provider in [LLMProviderID.claude, .local] {
            let chat = try Chat(ScriptedLLM(provider, [.late(call)]))
            let ends = chat.begin("send my draft")
            await chat.until { chat.llm.requests.count == 1 }
            chat.brain.cancel()
            await chat.until { ends.count > 0 }
            await chat.settle()
            #expect(ends.count == 1 && ended(chat))
            #expect(chat.hands?.tasks.isEmpty == true)
            #expect(chat.screen.reply.isEmpty && chat.brain.memory.history.isEmpty)
        }
    }
}
