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

    /// To show and to do are two things, and neither takes the chat's model.
    @Test func aChessMoveGoesToTheHandsAtOnce() async throws {
        let chat = try Chat(ScriptedLLM(.claude))
        chat.hands?.outcomes = [HandsOutcome(state: .done, notes: ["Knight g1 → f3"]), HandsOutcome(state: .done, notes: ["Pawn e2 → e4"]), HandsOutcome(state: .done, notes: ["Checkmate"])]
        chat.hands?.rings = ["Knight g1 → f3"]
        await chat.say("Какой лучший ход?")
        #expect(chat.hands?.shown == ["Какой лучший ход?"] && chat.screen.reply == "Knight g1 → f3" && chat.spoken.pieces == ["Knight g1 → f3\n"], "read out once")
        await chat.say("сделай ход за меня")
        #expect(chat.hands?.shown.count == 1 && chat.hands?.tasks.last == "сделай ход за меня" && chat.llm.requests.isEmpty)
        await chat.say("сыграй за меня партию для теста")
        #expect(chat.hands?.tasks.last == "сыграй за меня партию для теста" && chat.llm.requests.isEmpty)
    }

    @Test func whereAControlIsHeShowsAtOnce() async throws {
        let chat = try Chat(ScriptedLLM(.claude))
        chat.hands?.outcomes = [HandsOutcome(state: .done, notes: ["Open File", "Here it is"])]
        chat.hands?.rings = ["Open File", "Here it is"]
        await chat.say("Покажи, где кнопка экспорта")
        #expect(chat.hands?.shown == ["Покажи, где кнопка экспорта"] && chat.llm.requests.isEmpty)
        #expect(chat.screen.reply == "Here it is" && chat.spoken.pieces == ["Open File\n", "Here it is\n"], "each of them is heard once")
        #expect(chat.brain.memory.history.last == .assistant("Here it is"))
        for said in ["где кнопка сохранить?", "покажи мне, где тут настройки звука", "Где находится вкладка расширений", "где меню", "where is the export button?", "show me where the sound settings are", "where's the dark mode switch here?"] {
            #expect(InstantCommand.isForShowing(said, me: ""), "\(said)")
        }
        for said in ["где находится Франция", "где мой файл", "покажи, где агент остановился", "где кнопка сброса на роутере", "where is the reset button on my router", "where are you", "где настройки яркости в машине",
                     "where is the settings file of nginx", "кнопка", ""] {
            #expect(!InstantCommand.isForShowing(said, me: ""), "\(said)")
        }
        #expect(!InstantCommand.isForShowing("где моя вкладка", me: "He is Bob.") && !InstantCommand.isForShowing("где вкладка Марины", me: "Марина is his wife."), "only the chat knows whose that is")
    }

    @Test(arguments: [
        ("what should I open?", LLMProviderID.claude), ("write a list in Notes", .claude), ("open my list", .claude),
        ("open Notes and write a list", .local),   // a small model says of itself that it has done what it has not
    ])
    func whatTheChatsModelHasToMakeOut(said: String, provider: LLMProviderID) async throws {
        let chat = try Chat(ScriptedLLM(provider, [.says("Which one?"), fine]))
        try Data("The list is the one called Food.".utf8).write(to: chat.brain.meFile)
        await chat.say(said)
        #expect(chat.asked.count == 1 && chat.hands?.tasks == [] && chat.screen.reply == "Which one?")
    }

    /// "Now write that down" speaks of what was said before, and his hands were not there.
    @Test func theyLearnWhatWasSaidLast() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("One."), .says("Milk and \"eggs\".")]))
        chat.hands?.commands = ["next tab": "Done."]
        chat.hands?.outcomes = [HandsOutcome(state: .done, notes: ["Wrote it down."]), HandsOutcome(state: .failed, error: "No."), HandsOutcome(state: .done, notes: ["There."])]
        for said in ["first", "what do I need?", "next tab", "Open Notes and write that down", "click it again", "scroll down to the end"] { await chat.say(said) }
        #expect(chat.hands?.tasks == ["Open Notes and write that down", "click it again", "scroll down to the end"])
        #expect(chat.hands?.before[0] == """
            - The user: "first"
            - You: "One."
            - The user: "what do I need?"
            - You: "Milk and \\"eggs\\"."
            - The user: "next tab"
            - You: "OK."
            """)
        #expect(chat.hands?.before[2].hasSuffix("""
            - The user: "Open Notes and write that down"
            - You: "Wrote it down."
            - The user: "click it again"
            - You: "(that failed)"
            """) == true)
        #expect(chat.hands?.before[2].contains("first") == false && chat.hands?.before[2].contains("eggs") == true, "three turns of the talk, and the commands beside them")
        // A long answer is cut at its beginning. What the chat's own model asks for says what it means itself, unless the model
        // only passes the user's words on.
        let long = try Chat(ScriptedLLM(.claude, [.says(String(repeating: "a", count: 9000)), .calls("", useComputer("write it")), .says("Yes."), .calls("", useComputer("in Spanish, please"))]))
        long.hands?.outcomes = Array(repeating: HandsOutcome(state: .done, notes: ["Wrote it."]), count: 3)
        for said in ["tell me everything", "open Notes and write it", "and send it to her", "In Spanish, please."] { await long.say(said) }
        #expect(long.hands?.before.map(\.count) == [6000, 0, 6000])
    }

    /// A model that does not stream is not believed at once: he is asked whether it is so, as after an answer of the chat.
    @Test func whatTheHandsClaimIsCheckedWhereItCanBe() async throws {
        let says = ScriptedLLM.Step.verdict(#"{"claim": "sent the draft", "denied": false}"#)
        let chat = try Chat(ScriptedLLM(.gemini, [says, .verdict(#"{"shown": true}"#), says, .verdict(#"{"shown": false}"#)]))
        chat.hands?.outcomes = Array(repeating: HandsOutcome(state: .done, actions: ["Opening Mail"], notes: ["I sent it."]), count: 2)
        await chat.say("open Mail and send the draft")
        #expect(chat.screen.reply == "I sent it.")
        await chat.say("open Mail and send the other draft")
        #expect(chat.screen.reply == "I can't confirm this. What I really did: Opening Mail. My answer was: “I sent it.”")
        #expect(chat.checks.count == 4 && chat.asked.isEmpty)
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

    /// His hands go on with their task when they hear what has nothing to do with it. Then the chat's model says how it ended,
    /// and answers that. It gets no tools: the task would be done twice.
    @Test func whatWasAskedMeanwhileIsAnswered() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("The list is written, and 7 times 8 is 56.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Typing “milk”"], notes: ["Wrote the list."], added: ["by the way, what is 7 times 8?"])]
        #expect(await chat.say(list) == 1)
        #expect(chat.screen.reply == "The list is written, and 7 times 8 is 56." && chat.hands?.tasks == [list])
        let request = try #require(chat.llm.requests.first)
        #expect(chat.llm.requests.count == 1 && request.tools.isEmpty && request.messages.count == 1)
        #expect(request.messages[0].text.contains("Wrote the list.") && request.messages[0].text.contains("by the way, what is 7 times 8?"))
        #expect(chat.brain.memory.history.first?.text.contains("hands_report") == false)
        // The same where the chat's model has passed on all of it.
        let passed = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("write a list in Notes")), .says("It is written, and 56.")]))
        passed.hands?.outcomes = [HandsOutcome(state: .done, notes: ["Wrote the list."], added: ["what is 7 times 8?"])]
        await passed.say("write a list in Notes")
        #expect(passed.screen.reply == "It is written, and 56." && passed.llm.requests.count == 2)
    }

    /// "Close enough, thanks" is an answer, and no app is called "enough".
    @Test func whatOnlySoundsLikeAnOrderIsForTheChat() async throws {
        for said in ["Close enough, thanks", "Open Xyzzy and write a list", "Разверни ответ подробнее", "Open Notes and write down what the agents have finished"] {
            let chat = try Chat(ScriptedLLM(.claude, [.says("Fine.")]))
            await chat.say(said)
            #expect(chat.hands?.tasks == [] && chat.screen.reply == "Fine.", "\(said)")
        }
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
