import Foundation
import Testing
@testable import TishkaCore

/// What the chat's model is asked in a pause, before the sentence is known to be over.
@Suite @MainActor struct BrainEarlyTests {
    private func paused(_ words: String, _ steps: [ScriptedLLM.Step]) async throws -> Chat {
        let chat = try Chat(ScriptedLLM(.claude, steps))
        chat.brain.early(words)
        await chat.until { chat.llm.requests.count == 1 }
        await chat.settle()
        return chat
    }

    @Test func theAnswerIsReadyWhenTheSentenceEnds() async throws {
        let chat = try await paused("tell me a joke about cats", [.says("A cat walks in.")])
        #expect(chat.screen.events.isEmpty && !chat.brain.isBusy, "nothing shows before the end")
        #expect(await chat.say("Tell me a joke, about cats.") == 1)
        #expect(chat.screen.reply == "A cat walks in." && chat.llm.requests.count == 1)
        #expect(chat.brain.memory.history.count == 2)
    }

    @Test func aSentenceThatGoesOnGetsItsOwnAnswer() async throws {
        let chat = try await paused("tell me a joke", [.says("A cat walks in."), .says("A dog walks in.")])
        await chat.say("tell me a joke about dogs")
        #expect(chat.screen.reply == "A dog walks in." && chat.llm.requests.count == 2)
    }

    /// It goes on from what the model really read: its thinking belongs to that very text.
    @Test func whatItCallsForIsDoneOnlyThen() async throws {
        let chat = try await paused("reply to Boris that I am late", [.calls("", useComputer("reply to Boris")), .says("Done.")])
        let hands = try #require(chat.hands)
        #expect(hands.tasks.isEmpty)
        await chat.say("Reply to Boris that I am late.")
        #expect(hands.tasks == ["reply to Boris"] && chat.llm.requests.count == 2)
        #expect(chat.llm.requests.last?.messages.first == chat.llm.requests.first?.messages.first)
    }

    @Test func anAnswerFromAnotherMomentIsNone() async throws {
        let chat = try await paused("tell me a joke", [.says("Old."), .says("New.")])
        chat.brain.clock = { Date(timeIntervalSince1970: 1_798_117_440 + 60) }
        await chat.say("tell me a joke")
        #expect(chat.screen.reply == "New.")
    }

    @Test func aStopEndsItAsWell() async throws {
        let chat = try await paused("tell me a joke", [.hang])
        let ends = chat.begin("tell me a joke")
        await chat.settle()
        chat.brain.cancel()
        await chat.until { ends.count > 0 }
        #expect(ends.count == 1 && chat.screen.stopped && chat.llm.requests.count == 1)
    }

    @Test func aCommandAndOtherModelsAreAskedNothing() async throws {
        for (words, provider) in [("press Save", LLMProviderID.claude), ("lock the screen", .claude), ("where is the Save button?", .claude), ("покажи лучший ход", .claude), ("tell me a joke", .gemini), ("tell me a joke", .local), ("tell me a joke", .apple)] {
            let chat = try Chat(ScriptedLLM(provider, []))
            chat.brain.early(words)
            try await Task.sleep(for: .milliseconds(30))
            #expect(chat.llm.requests.isEmpty, "\(words)")
        }
    }
}
