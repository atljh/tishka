import Foundation
import Testing
@testable import TishkaCore

/// What is for his hands beyond doubt goes to them as it was said: the chat's model is not asked first, nor afterwards.
@MainActor @Suite struct BrainStraightTests {
    private let list = "Open Notes and write a list"
    private func ran(_ how: String) -> String { "hands, asked for \"\(list)\": \(how)" }
    /// Of what a model says that does not stream, another request asks whether it is so.
    private let fine = ScriptedLLM.Step.verdict(#"{"claim": "none", "denied": false}"#)

    @Test func theHandsAreAskedAtOnceAndAnswerThemselves() async throws {
        let chat = try Chat(ScriptedLLM(.claude))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Notes", "Typing “milk”"], notes: ["Looking for the note", "Wrote the list."])]
        #expect(await chat.say(list) == 1)
        #expect(chat.llm.requests.isEmpty && chat.hands?.instants == [list] && chat.hands?.tasks == [list] && chat.hands?.asked == [list])
        #expect(chat.screen.events == [.heard(list), .began, .text("Wrote the list."), .ended] && chat.spoken.pieces == ["Wrote the list."])
        #expect(chat.brain.memory.history == [
            .user(chat.turn(list) + "\n\n<what_ran>\n\(ran("done. looked at the screen. Steps that ran: Opening Notes, Typing “milk”"))\n</what_ran>"),
            .assistant("Wrote the list."),
        ])
    }

    @Test(arguments: [
        ("what should I open?", false, false, LLMProviderID.claude), ("write a list in Notes", false, false, .claude),   // no such word, or a question
        ("open it", true, false, .claude), ("open my list", false, true, .claude),   // it takes to know what was said, or who they are
        ("open Notes and write a list", false, false, .local),   // a small model says of itself that it has done what it has not
    ])
    func whatTheChatsModelHasToMakeOut(said: String, before: Bool, known: Bool, provider: LLMProviderID) async throws {
        let chat = try Chat(ScriptedLLM(provider, (before ? [.says("Hello.")] : []) + [.says("Which one?"), fine]))
        if before { await chat.say("hello") }
        if known { try Data("The list is the one called Food.".utf8).write(to: chat.brain.meFile) }
        await chat.say(said)
        #expect(chat.asked.count == (before ? 2 : 1) && chat.hands?.tasks == [] && chat.screen.reply == "Which one?")
    }

    @Test func withoutThatItGoesStraightThere() async throws {
        let chat = try Chat(ScriptedLLM(.gemini, [.says("Hello."), fine]))
        for said in ["hello", list] { await chat.say(said) }
        #expect(chat.asked.count == 1 && chat.hands?.tasks == [list] && chat.screen.reply == "Done.")
        // Nothing of the user's is in a file that is empty.
        let other = try Chat(ScriptedLLM(.claude))
        try Data(" \n".utf8).write(to: other.brain.meFile)
        await other.say("open my list")
        #expect(other.hands?.tasks == ["open my list"])
    }

    @Test func whatWentWrongIsToldAsItIs() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("I tried.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .failed, error: "I can't see your screen.")]
        #expect(await chat.say(list) == 1)
        #expect(chat.screen.reply == "I can't see your screen." && chat.llm.requests.isEmpty)
        #expect(chat.brain.memory.history == [
            .user(chat.turn(list) + "\n\n<what_ran>\n\(ran("FAILED I can't see your screen. Steps that ran: none"))\n</what_ran>"), .assistant("(that failed)"),
        ])
    }

    /// As after a refusal of the chat's own model: the words would get what follows declined as well.
    @Test func whatTheHandsModelDeclinedIsNotKept() async throws {
        let chat = try Chat(ScriptedLLM(.claude))
        chat.hands?.outcomes = [HandsOutcome(state: .refused, notes: ["I declined that one."])]
        await chat.say(list)
        #expect(chat.screen.reply == "I'd rather not get into that one." && chat.brain.memory.history.isEmpty)
    }

    @Test func aHaltIsAHalt() async throws {
        let chat = try Chat(ScriptedLLM(.claude))
        chat.hands?.outcomes = [HandsOutcome(state: .stopped, actions: ["Opening Notes"], notes: ["You stopped me."], halted: true)]
        await chat.say(list)
        #expect(chat.screen.reply == "OK, I stopped." && chat.screen.stopped && chat.llm.requests.isEmpty)
        #expect(chat.brain.memory.ran == [ran("stopped. looked at the screen. Steps that ran: Opening Notes")])
        // Stopped by the button, or by a word.
        chat.hands?.waitsForStop = true
        let ends = chat.begin(list)
        await chat.until { chat.hands?.isBusy == true }
        #expect(chat.brain.interject("stop"))
        await chat.until { ends.count > 0 }
        #expect(chat.hands?.stops == 1 && chat.screen.stopped && chat.llm.requests.isEmpty)
    }

    /// "No, I'm still writing": the task is over, and somebody has to answer that.
    @Test func whatWasSaidBesideANoIsAnswered() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("All right, tell me when.")]))
        var stopped = HandsOutcome(state: .stopped, notes: ["I stopped because you went to another app."], added: ["use the blue one", "no, I'm still writing"])
        stopped.unheard = true
        chat.hands?.outcomes = [stopped]
        #expect(await chat.say(list) == 1)
        #expect(chat.screen.reply == "All right, tell me when." && chat.llm.requests.count == 1)
        let asked = try #require(chat.llm.requests.first?.messages)
        #expect(asked.count == 3 && asked[1] == .assistant("(stopped)") && asked[2] == .user(chat.turn("no, I'm still writing")))
        #expect(asked[0].text.contains("then the user said \"use the blue one\", then the user said \"no, I'm still writing\": stopped"))
    }
}
