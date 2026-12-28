import Foundation
import Testing
@testable import TishkaCore

/// However a turn ends, it ends: the island is told, `isBusy` clears, `onEnd` runs once.
@Suite @MainActor struct BrainEndingsTests {
    private let rateLimited = LLMError(kind: .rateLimited, provider: .claude, status: 429, message: "I've hit the rate limit. Try me again in a minute.")
    private let record = "hands, asked for \"send the draft\": done. looked at the screen. Steps that ran: Opening Mail"
    private let refusal = ScriptedLLM.Step.says("", stop: .refusal)

    /// A turn whose words are gone: only what his hands did is left of it.
    private func deeds(_ lines: String) -> [LLMMessage] {
        [.user("(what was said here is gone)\n\n<what_ran>\n\(lines)\n</what_ran>"), .assistant("(done)")]
    }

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

    /// The provider says so itself: what came is not what the tools ask for.
    @Test func aMisshapenReplyIsSaidToBeOne() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("", stop: .misshapen)]))
        #expect(await chat.say("hello") == 1)
        #expect(chat.screen.reply == "The reply came out in the wrong shape. Try me again." && ended(chat))
    }

    @Test func ofARefusedTurnOnlyWhatHisHandsDidIsRemembered() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft")), .says("Here is how", stop: .refusal), .says("I did.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail", "Pressing Send"])]
        #expect(await chat.say("send it") == 1)
        #expect(chat.screen.reply == "Opening Mail. Here is how\nI'd rather not get into that one.")
        await chat.say("did you send it?")
        // Forgotten, he would deny it and do it twice. The words are not kept, nor the record that quotes them.
        let steps = "hands. Steps that ran: Opening Mail, Pressing Send"
        #expect(chat.llm.requests.last?.messages == deeds(steps) + [.user(chat.turn("did you send it?"))])
        #expect(chat.brain.memory.ran == [steps])
    }

    @Test func aRefusalAfterHeOnlyLookedLeavesNoTrace() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Looking.", lookAtScreen()), refusal]))
        await chat.say("what does it say?")
        #expect(chat.brain.memory.history.isEmpty && chat.brain.memory.ran.isEmpty)
    }

    @Test func twoRefusalsInARowStartHimAfresh() async throws {
        // Kept before anybody could decline them, the words would get every later message declined.
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("send the draft")), .says("Sent."), .fail(rateLimited), refusal, refusal, .says("Hello.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
        for words in ["send it", "something he will not do", "try again", "hello", "hello?"] { await chat.say(words) }
        #expect(chat.llm.requests.last?.messages == deeds(record) + [.user(chat.turn("hello?"))])
    }

    @Test func aStepThatQuotesTheWordsDoesNotStayEither() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("type it")), refusal, refusal, .says("Hello.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Typing “something he will not do”"])]
        for words in ["write something he will not do", "hello", "hello?"] { await chat.say(words) }
        #expect(chat.llm.requests.last?.messages == [.user(chat.turn("hello?"))])
    }

    @Test func aRefusalAfterAnAnswerLeavesTheConversationAlone() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("One."), refusal, .says("Two."), refusal, .says("Three.")]))
        for words in ["first", "something he will not do", "second", "something he will not do", "third"] { await chat.say(words) }
        #expect(chat.llm.requests.last?.messages == [
            .user(chat.turn("first") + "\n\n<what_ran>\nnothing\n</what_ran>"), .assistant("One."),
            .user(chat.turn("second") + "\n\n<what_ran>\nnothing\n</what_ran>"), .assistant("Two."),
            .user(chat.turn("third")),
        ])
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

    @Test func startingAfreshHeStillKnowsWhatHisHandsDid() async throws {
        let tooLong = LLMError(kind: .tooLong, provider: .claude, status: 413, message: "That is too much for me to take in at once.")
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("send the draft")), .says("Sent."), .fail(tooLong), .fail(tooLong), .says("Hello.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
        for words in ["send it", "a long question", "did you send it?"] { await chat.say(words) }
        #expect(chat.llm.requests.last?.messages == deeds(record) + [.user(chat.turn("did you send it?"))])
        // With nothing else left it was too much all the same: the next message goes alone.
        await chat.say("hello")
        #expect(chat.llm.requests.last?.messages == [.user(chat.turn("hello"))])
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
        #expect(chat.screen.events == [.heard("hello"), .began, .ended] && chat.screen.stopped)
        #expect(ended(chat))
        #expect(chat.hands?.stops == 0)   // his hands were not at work: nothing to stop
        #expect(chat.brain.memory.history.isEmpty)
        // And he is ready for the next message.
        #expect(await chat.say("hello again") == 1)
        #expect(chat.screen.reply == "Hello." && !chat.screen.stopped)
    }

    /// Before a sentence is over his hands hear only of what will go to them as it was said.
    @Test func onlyWhatIsForHisHandsBeyondDoubtIsAskedEarly() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Once upon a time.")])), hands = try #require(chat.hands)
        try "My sister is Anna.".write(to: chat.brain.meFile, atomically: true, encoding: .utf8)
        for words in ["tell me a story", "press the button that Anna likes", "press what?", "click the link in my letter", "press the blue button"] { chat.brain.early(words) }
        await chat.until { !hands.early.isEmpty }
        await chat.settle()
        #expect(hands.early == ["press the blue button"] && hands.tasks.isEmpty)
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

    /// Stop, Esc twice or a locked screen reach his hands and not the brain. The model must not get to go on all the same.
    @Test func aStopHisHandsWereToldEndsTheWholeTurn() async throws {
        let again = [useComputer("send the draft"), useComputer("empty the trash", id: "call-2")]
        let chat = try Chat(ScriptedLLM(.gemini, [.calls("Opening Mail.", again[0], again[1]), .calls("Once more.", again[0]), .says("Fine.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .stopped, actions: ["Opening Mail"], halted: true)]
        #expect(await chat.say("send my draft, then empty the trash") == 1)
        #expect(chat.hands?.tasks == ["send the draft"] && chat.llm.requests.count == 1)
        #expect(chat.screen.reply == "Opening Mail.\nOK, I stopped.")
        #expect(ended(chat) && chat.screen.stopped)
        #expect(chat.brain.memory.ran == ["hands, asked for \"send the draft\": stopped. looked at the screen. Steps that ran: Opening Mail"])
    }

    /// Stopped by a question answered with Cancel, he may still say something, or try another way.
    @Test func aTaskThatStoppedByItselfDoesNotEndTheTurn() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("send the draft")), .says("Then I won't.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .stopped)]
        await chat.say("send my draft")
        #expect(chat.screen.reply == "Then I won't." && !chat.screen.stopped)
    }

    @Test(arguments: ["stop", "Stop!", "stop it", "Стоп.", "хватит", "Тишка, стой", "No, stop!", "OK, that's enough now", "Нет, нет, стоп!", "ну всё, хватит"])
    func theWordStopStopsHim(word: String) async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft"))]))
        let hands = try #require(chat.hands)
        hands.waitsForStop = true
        let ends = chat.begin("send my draft")
        await chat.until { hands.tasks.count == 1 }
        #expect(await chat.say(word) == 1)
        await chat.until { ends.count > 0 }
        #expect(hands.stops == 1 && ended(chat))
        #expect(chat.screen.notices.isEmpty)
    }

    @Test(arguments: ["stop the music when it is done", "don't stop", "what about the draft?", "не останавливайся", "этого не хватит", "no, stop at the second one"])
    func anythingElseSaidMeanwhileDoesNot(words: String) async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang]))
        chat.begin("send my draft")
        await chat.until { chat.llm.requests.count == 1 }
        await chat.say(words)
        #expect(chat.brain.isBusy && chat.screen.notices == ["Still thinking about the last one."])
        chat.brain.cancel()
    }

    @Test func whatIsSaidWhileHisHandsWorkIsForThem() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("On it.", useComputer("open the mail")), .says("Done.")]))
        let hands = try #require(chat.hands)
        hands.waitsForStop = true
        let ends = chat.begin("open the mail")
        await chat.until { hands.isBusy }
        #expect(hands.asked == ["open the mail"])
        #expect(await chat.say(" no, the calendar ") == 1, "it has no reply of its own")
        #expect(chat.brain.interject("and find Monday"), "or by voice")
        #expect(hands.heard == ["no, the calendar", "and find Monday"])
        #expect(chat.screen.events.suffix(2) == [.heard("no, the calendar"), .heard("and find Monday")] && chat.screen.notices.isEmpty)
        #expect(chat.brain.interject("стоп"))
        await chat.until { ends.count > 0 }
        #expect(hands.stops == 1 && hands.heard.count == 2)
        #expect(!chat.brain.interject("and find Tuesday"), "nothing is running: that would be a message")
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
        // The stopped turn has not unwound yet: whoever replaces a turn does not wait for it, and sees at once that he was heard.
        let second = chat.begin("second")
        #expect(chat.brain.isBusy && first.count == 0)
        #expect(chat.screen.events == [.heard("first"), .began, .ended, .heard("second"), .began])
        await chat.until { second.count > 0 }
        await chat.settle()
        #expect(first.count == 1 && second.count == 1 && !chat.brain.isBusy)
        #expect(chat.screen.events == [.heard("first"), .began, .ended, .heard("second"), .began, .text("Second answer."), .ended])
    }

    @Test func theNextTurnDoesNothingUntilTheStoppedOneHasUnwound() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft")), .says("Second answer.")]))
        let hands = try #require(chat.hands)
        hands.waitsForStop = true
        hands.slowToStop = true
        let first = chat.begin("first")
        await chat.until { hands.tasks.count == 1 }
        chat.brain.cancel()
        let second = chat.begin("second")
        await chat.settle()
        // Two at once would mix in his hands and in the memory.
        #expect(hands.stops == 1 && hands.instants == ["first"] && first.count == 0)
        hands.comeBack()
        await chat.until { second.count > 0 }
        #expect(first.count == 1 && chat.screen.reply == "Second answer.")
        // It knows what the stopped one did.
        #expect(chat.llm.requests.last?.messages.first?.text.contains("stopped. looked at the screen. Steps that ran: Opening Mail") == true)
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
        #expect(chat.screen.events == [.heard("first"), .began, .ended, .heard("lock the screen"), .began, .ended] && chat.screen.stopped)
    }

    @Test func aChatClosedAfterEverythingWasStoppedStaysClosed() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang]))
        let island = Island()
        chat.brain.surface = ChatSurface(island)
        let first = chat.begin("first")
        await chat.until { chat.llm.requests.count == 1 }
        chat.brain.cancel()
        let second = chat.begin("second")
        #expect(island.snapshot.chat?.heard == "second")
        chat.brain.cancel()
        island.handle(.closeChat)
        await chat.until { first.count > 0 && second.count > 0 }
        await chat.settle()
        #expect(first.count == 1 && second.count == 1 && island.snapshot.chat == nil)
    }

    @Test func aLateWordOfAStoppedTurnStaysOutOfTheNextReply() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Hello.")]))
        let hands = try #require(chat.hands)
        hands.commands = ["lock the screen": "Locked."]
        hands.waitsForStop = true
        let first = chat.begin("lock the screen")
        await chat.until { hands.isBusy }
        chat.brain.cancel()   // too late: it is done all the same
        #expect(await chat.say("hello") == 1)
        #expect(first.count == 1 && chat.screen.reply == "Hello." && chat.spoken.pieces == ["Hello."])
        #expect(chat.brain.memory.ran == ["command \"lock the screen\": Locked."])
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
