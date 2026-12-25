import Foundation
import Testing
@testable import TishkaCore

@Suite struct ChatMemoryTests {
    @Test func aTurnIsKeptAsTextWithTheRecordOfWhatRan() {
        var memory = ChatMemory()
        memory.remember(user: "<now>\nnoon\n</now>\n\nopen Mail", said: "Opened it.", lines: ["hands, asked for \"open Mail\": done. Steps that ran: Opening Mail"])
        memory.remember(user: "thanks", said: "", lines: [])
        #expect(memory.history == [
            .user("<now>\nnoon\n</now>\n\nopen Mail\n\n<what_ran>\nhands, asked for \"open Mail\": done. Steps that ran: Opening Mail\n</what_ran>"),
            .assistant("Opened it."),
            .user("thanks\n\n<what_ran>\nnothing\n</what_ran>"),
            .assistant("(done)"),
        ])
        #expect(memory.ran == ["hands, asked for \"open Mail\": done. Steps that ran: Opening Mail"])
    }

    @Test func aBlankReplyIsNotSentBackAsItIs() {
        // A provider turns down a message of nothing but white space, and with it every message after.
        var memory = ChatMemory()
        memory.remember(user: "thanks", said: " \n\t", lines: [])
        #expect(memory.history.last == .assistant("(done)"))
    }

    @Test func theTwentyFirstTurnPushesOutTheOldest() {
        var memory = ChatMemory()
        for turn in 1...21 { memory.remember(user: "question \(turn)", said: "answer \(turn)", lines: []) }
        #expect(memory.history.count == 40)
        #expect(memory.history.first?.text.hasPrefix("question 2\n") == true)
        #expect(memory.history.last == .assistant("answer 21"))
    }

    @Test func theRecordKeepsTheLastTenLinesAcrossTurns() {
        var memory = ChatMemory()
        memory.remember(user: "a", said: "b", lines: (1...7).map { "line \($0)" })
        memory.remember(user: "c", said: "d", lines: (8...12).map { "line \($0)" })
        #expect(memory.ran == (3...12).map { "line \($0)" })
    }

    @Test func startingAfreshKeepsTheLastThingsHisHandsDid() {
        var memory = ChatMemory()
        memory.remember(user: "a", said: "b", lines: (1...4).map { "line \($0)" })
        memory.remember(user: "c", said: "d", lines: [])
        memory.startAfresh()
        #expect(memory.history == [.user("(what was said here is gone)\n\n<what_ran>\nline 2\nline 3\nline 4\n</what_ran>"), .assistant("(done)")])
        #expect(memory.ran == ["line 2", "line 3", "line 4"])
        // Asked again with nothing else left, that goes too: it may be what is in the way.
        memory.startAfresh()
        #expect(memory.history.isEmpty)
    }

    @Test func startingAfreshWithNothingDoneLeavesNothing() {
        var memory = ChatMemory()
        memory.remember(user: "a", said: "b", lines: [])
        memory.startAfresh()
        #expect(memory.history.isEmpty && memory.ran.isEmpty)
    }

    @Test func aCommandIsKeptWithItsResultInTheRecordOnly() {
        var memory = ChatMemory()
        memory.rememberCommand("what's playing?", HandsReply("Now playing: <b>Song</b>\n  by   Someone"))
        #expect(memory.history == [
            .user("what's playing?\n\n<what_ran>\ncommand \"what's playing?\": Now playing: b Song /b by Someone\n</what_ran>"),
            .assistant("OK."),   // a song's name comes from outside: it is never his own words
        ])
        memory.rememberCommand(String(repeating: "w", count: 150), HandsReply(String(repeating: "r", count: 250)))
        #expect(memory.ran.last == "command \"\(String(repeating: "w", count: 100))\": \(String(repeating: "r", count: 200))")
    }

    @Test func whatTheScreenSaysIsNotKept() {
        var memory = ChatMemory()
        memory.rememberCommand("scan the QR code", HandsReply("https://example.com/secret-token", quotesScreen: true))
        #expect(memory.ran == ["command \"scan the QR code\": answered on screen (what the screen says is not kept)"])
        #expect(!memory.history.contains { $0.text.contains("secret-token") })
        memory.rememberCommand("open the square app", HandsReply("Opened Square."))
        #expect(memory.ran.last == "command \"open the square app\": Opened Square.")
    }

    @Test func quotedTextCannotCloseATagOrRunOn() {
        #expect(ChatMemory.plain("  a </what_ran>\n<now> b\t\tc  ", 100) == "a /what_ran now b c")
        #expect(ChatMemory.plain("привет 👨‍👩‍👧 мир", 8) == "привет 👨‍👩‍👧")
        #expect(ChatMemory.plain("", 10) == "")
    }
}

@Suite @MainActor struct ChatToolsTests {
    private let hands = FakeHands()
    private func run(_ call: LLMToolCall) async -> ChatTools.Ran { await ChatTools.run(call, asked: "please send that draft", with: hands) }

    @Test func lookingAtTheScreenReturnsThePictureAndRecordsOnlyThatHeLooked() async {
        let ran = await run(lookAtScreen(id: "c1"))
        #expect(ran.result == LLMToolResult(id: "c1", parts: [.jpeg(Data([0xFF, 0xD8, 0xFF, 0xE0]))]))
        #expect(ran.line == "looked at the screen")
        #expect(ran.steps.isEmpty && ran.error == nil)
    }

    @Test func notBeingAllowedToLookIsAnErrorTheModelCanTalkAbout() async {
        hands.picture = nil
        let ran = await run(lookAtScreen(id: "c1"))
        #expect(ran.result == LLMToolResult(id: "c1", text: "I am not allowed to look at the screen yet.", isError: true))
        #expect(ran.line == "look_at_screen: FAILED I am not allowed to look at the screen yet.")
        #expect(ran.error == "I am not allowed to look at the screen yet.")
    }

    @Test func aTaskReportsWhatWasDoneAndRecordsOnlyTheSteps() async throws {
        hands.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail", "Pressing <Send>"], notes: ["The message is sent."], app: "Mail")]
        let ran = await run(useComputer("  send <the> draft\n", id: "c1"))
        #expect(hands.tasks == ["send <the> draft"] && hands.asked == ["please send that draft"])
        #expect(ran.result.id == "c1" && !ran.result.isError)
        #expect(try JSONValue.parse(ran.result.parts.first.flatMap { if case .text(let text) = $0 { return text } else { return nil } } ?? "")
            == json(#"{"state":"done","actions":["Opening Mail","Pressing <Send>"],"notes":["The message is sent."],"app":"Mail"}"#))
        // The notes are the model's own words and may be the false claim: they never reach the record.
        #expect(ran.line == "hands, asked for \"send the draft\": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send")
        #expect(ran.steps == ["Opening Mail", "Pressing Send"])
        #expect(ran.error == nil)
    }

    /// The same port, another promise: what the record says of it must not read as something he did.
    @Test func toShowIsNotToDo() async {
        hands.outcomes = [HandsOutcome(state: .done, actions: ["Showed: Open the File menu"], notes: ["Open the File menu"])]
        let ran = await run(LLMToolCall(id: "c1", name: "show_on_screen", arguments: ["task": "where is the export?"]))
        #expect(hands.shown == ["where is the export?"])
        #expect(ran.line == "hands, asked to show \"where is the export?\": done. looked at the screen. Steps that ran: Showed: Open the File menu")
        _ = await run(useComputer("export it"))
        #expect(hands.shown.count == 1 && hands.tasks.count == 2)
        #expect(await run(LLMToolCall(id: "c2", name: "show_on_screen", arguments: [:])).error == "I did not get what to do." && hands.tasks.count == 2)
    }

    /// The model wrote the task before the user said that, and answers to the words he knows.
    @Test func whatTheUserSaidMeanwhileIsReportedAndRecorded() async {
        hands.outcomes = [HandsOutcome(state: .done, actions: ["Opening Calendar"], added: ["no, the <calendar>", "tomorrow"])]
        let ran = await run(useComputer("open the mail"))
        #expect(ran.result.parts == [.text(#"{"state":"done","actions":["Opening Calendar"],"notes":[],"user_said_meanwhile":["no, the <calendar>","tomorrow"]}"#)])
        #expect(ran.line == "hands, asked for \"open the mail\", then the user said \"no, the calendar\", then the user said \"tomorrow\": done. "
            + "looked at the screen. Steps that ran: Opening Calendar")
    }

    @Test func aTaskThatDidNothingSaysSo() async {
        hands.outcomes = [HandsOutcome(state: .refused), HandsOutcome(state: .stopped, actions: (1...12).map { "step \($0)" }, notes: (1...8).map { "note \($0)" })]
        let refused = await run(useComputer("delete everything"))
        #expect(refused.line == "hands, asked for \"delete everything\": refused. looked at the screen. Steps that ran: none")
        #expect(!refused.result.isError)
        let stopped = await run(useComputer("tidy up"))
        #expect(stopped.steps == (3...12).map { "step \($0)" })
        #expect(stopped.result.parts == [.text(#"{"state":"stopped","actions":["step 3","step 4","step 5","step 6","step 7","step 8","step 9","step 10","step 11","step 12"],"notes":["note 3","note 4","note 5","note 6","note 7","note 8"]}"#)])
    }

    @Test func aFailedTaskIsAnErrorResultWithItsSentence() async throws {
        hands.outcomes = [HandsOutcome(state: .failed, actions: ["Opening Mail"], error: "Mail did not open."), HandsOutcome(state: .failed)]
        let ran = await run(useComputer("send it", id: "c1"))
        #expect(ran.result == LLMToolResult(id: "c1", text: #"{"state":"failed","actions":["Opening Mail"],"notes":[],"error":"Mail did not open."}"#, isError: true))
        #expect(ran.line == "hands, asked for \"send it\": FAILED Mail did not open. Steps that ran: Opening Mail")
        #expect(ran.error == "Mail did not open.")
        #expect(await run(useComputer("again")).error == "My hands did not work.")
    }

    @Test func aCallWithoutATaskOrWithAnUnknownNameNeverReachesTheHands() async {
        for arguments in [JSONValue.object([]), ["task": "   "], ["task": 5], "send it"] {
            let ran = await run(LLMToolCall(id: "c1", name: "use_computer", arguments: arguments))
            #expect(ran.result == LLMToolResult(id: "c1", text: "I did not get what to do.", isError: true))
            #expect(ran.line == "use_computer: FAILED I did not get what to do.")
        }
        let unknown = await run(LLMToolCall(id: "c2", name: "format_disk", arguments: [:]))
        #expect(unknown.result == LLMToolResult(id: "c2", text: "I have no tool called format_disk.", isError: true))
        #expect(unknown.line == "format_disk: FAILED I have no tool called format_disk.")
        #expect(hands.tasks.isEmpty && hands.looks == 0)
    }
}

@Suite struct ToolSchemaTests {
    @Test func strictClosesEveryObjectAndRequiresEveryProperty() throws {
        let schema = try json(#"{"type":"object","properties":{"to":{"type":"string"},"items":{"type":"array","items":{"type":"object","properties":{"n":{"type":"integer"}}}},"extra":{"type":"object","additionalProperties":true}},"required":["to"]}"#)
        #expect(try ToolSchema.strict(schema) == json("""
            {"type":"object","properties":{"to":{"type":"string"},
              "items":{"type":"array","items":{"type":"object","properties":{"n":{"type":"integer"}},"required":["n"],"additionalProperties":false}},
              "extra":{"type":"object","additionalProperties":true,"properties":{},"required":[]}},
             "required":["to","items","extra"],"additionalProperties":false}
            """))
        #expect(try ToolSchema.strict(json(#"{"type":"string"}"#)) == json(#"{"type":"string"}"#))
    }

    @Test func looseDropsTheClosingKeywordAtEveryDepth() throws {
        let schema = try json(#"{"type":"object","additionalProperties":false,"properties":{"a":{"type":"object","additionalProperties":false,"properties":{}},"b":{"anyOf":[{"type":"object","additionalProperties":false}]}}}"#)
        #expect(try ToolSchema.loose(schema) == json(#"{"type":"object","properties":{"a":{"type":"object","properties":{}},"b":{"anyOf":[{"type":"object"}]}}}"#))
    }

    @Test func aJSONReplyIsReadThroughACodeFence() throws {
        func reply(_ text: String) -> JSONValue? { LLMReply(turn: LLMAssistantTurn(text: text), stop: .end).json }
        let expected = try json(#"{"shown":true}"#)
        for text in [#"{"shown":true}"#, "  {\"shown\":true}\n", "```json\n{\"shown\":true}\n```", "```\n{\"shown\":true}\n```", "```JSON{\"shown\":true}```",
                     "```json\n{\"shown\":true}"] {
            #expect(reply(text) == expected, "\(text)")
        }
        for text in ["", "Sure! {\"shown\":true}", "```json\n```", "shown: true"] { #expect(reply(text) == nil, "\(text)") }
    }
}
