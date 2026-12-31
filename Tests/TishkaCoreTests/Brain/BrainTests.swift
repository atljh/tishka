import Foundation
import Testing
@testable import TishkaCore

/// The chat loop with a model that streams (Claude's way).
@Suite @MainActor struct BrainTests {
    private let mailDone = HandsOutcome(state: .done, actions: ["Opening Mail", "Pressing Send"], notes: ["The message is sent."], app: "Mail")

    // MARK: Entry and routing

    @Test func anEmptyMessageEndsAtOnce() async throws {
        let chat = try Chat(ScriptedLLM())
        #expect(await chat.say("  \n ") == 1)
        #expect(chat.screen.events.isEmpty)
        #expect(chat.llm.requests.isEmpty && chat.hands?.instants.isEmpty == true)
        #expect(!chat.brain.isBusy)
    }

    @Test func aLongMessageIsCut() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Too long to read.")]))
        await chat.say("  " + String(repeating: "д", count: 5000))
        #expect(chat.screen.events.first == .heard(String(repeating: "д", count: 4000)))
    }

    @Test func anInstantCommandNeedsNoModel() async throws {
        let chat = try Chat(ScriptedLLM())
        chat.hands?.commands = ["lock the screen": "Locked."]
        #expect(await chat.say(" lock the screen ") == 1)
        #expect(chat.screen.events == [.heard("lock the screen"), .began, .text("Locked."), .ended])
        #expect(chat.spoken.pieces == ["Locked."])
        #expect(chat.llm.requests.isEmpty)
        // Kept as a command: the result lives in the record, never in his own words.
        #expect(chat.brain.memory.history == [.user("lock the screen\n\n<what_ran>\ncommand \"lock the screen\": Locked.\n</what_ran>"), .assistant("OK.")])
    }

    /// It stands on the island, and the voice only hears that there is nothing to say.
    @Test func whatIsSeenIsShownAndNotReadOut() async throws {
        let chat = try Chat(ScriptedLLM())
        chat.hands?.commands = ["open Notes": "Opened Notes."]
        chat.hands?.isSeen = true
        #expect(await chat.say("open Notes") == 1)
        #expect(chat.screen.reply == "Opened Notes." && chat.spoken.pieces == [""])
        #expect(chat.brain.memory.history.first == .user("open Notes\n\n<what_ran>\ncommand \"open Notes\": Opened Notes.\n</what_ran>"))
    }

    @Test func aMessageDuringATurnIsRefusedNotQueued() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.hang]))
        let first = chat.begin("first")
        #expect(chat.brain.isBusy)
        let second = chat.begin("second")
        await chat.until { second.count > 0 }
        #expect(second.count == 1 && first.count == 0)
        #expect(chat.screen.notices == ["Still thinking about the last one."])
        chat.brain.cancel()
        await chat.until { first.count > 0 }
        await chat.settle()
        #expect(first.count == 1 && second.count == 1)
        #expect(chat.screen.events == [.heard("first"), .began, .notice("Still thinking about the last one."), .ended])
        #expect(chat.hands?.instants == ["first"])
    }

    // MARK: A turn

    @Test func aQuestionIsAnsweredAsItStreams() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.reply(LLMReply(turn: LLMAssistantTurn(text: "Two agents are busy."), stop: .end),
                                                         pieces: ["Two agents ", "are busy."])]))
        #expect(await chat.say("who is working?") == 1)
        #expect(chat.screen.events == [.heard("who is working?"), .began, .text("Two agents "), .text("are busy."), .ended])
        #expect(chat.spoken.pieces == ["Two agents ", "are busy."])
        #expect(!chat.brain.isBusy)

        let request = try #require(chat.llm.requests.first)
        #expect(chat.llm.requests.count == 1)   // a streamed reply is already on screen: no second opinion
        #expect(request.tier == .fast && request.maxTokens == 4000 && request.effort == .low)
        #expect(request.tools == ChatTools.all && request.toolChoice == .auto && request.oneToolAtATime)
        #expect(request.cacheSystem)
        #expect(request.system == Persona.text(hands: true, soul: "", me: ""))
        #expect(request.messages == [.user(chat.turn("who is working?"))])
    }

    /// It stands beside the ring already.
    @Test func whatHeShowsIsReadAloudAndNotWritten() async throws {
        let call = LLMToolCall(id: "c1", name: "show_on_screen", arguments: ["task": "show the export"])
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", call), .says("There it is.")]))
        chat.hands?.rings = ["Open the File menu", "Choose Export"]
        await chat.say("where is the export?")
        #expect(chat.spoken.pieces == ["Open the File menu\n", "Choose Export\n", "There it is."] && chat.screen.reply == "There it is.")
    }

    @Test func onTheIslandTheQuestionStandsAboveItsReply() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Two agents are busy."), .hang]))
        let island = Island()   // the real one, where every other test has a recorder
        chat.brain.surface = ChatSurface(island)
        await chat.say("who is working?")
        #expect(island.snapshot.chat?.heard == "who is working?")
        #expect(island.snapshot.chat?.reply == "Two agents are busy." && island.snapshot.chat?.replying == false)
        // A refused message is not echoed: above the reply to come stands the question it answers.
        chat.begin("since when?")
        chat.begin("hello?")
        #expect(island.snapshot.chat?.heard == "since when?")
        chat.brain.cancel()
    }

    @Test func theNowNoteTravelsWithTheWordsNotWithThePersona() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("Yes.")]))
        chat.brain.ambientMood = { .music }
        chat.screen.sessions = [SessionActivity(agent: "Codex", project: "api", state: "working", activity: "running the tests",
                                                at: chat.brain.clock().addingTimeInterval(-300))]
        await chat.say("anything going on?")
        let request = try #require(chat.llm.requests.first)
        let words = try #require(request.messages.last?.text)
        #expect(words.hasPrefix("<now>\nLocal time: "))
        #expect(words.hasSuffix("Music is playing.\nCodex in api: working, last: running the tests (5 min ago)\n</now>\n\nanything going on?"))
        #expect(!request.system.contains("Local time") && !request.system.contains("Codex"))
    }

    @Test func theUsersFilesAreReadForEveryMessage() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("One."), .says("Two.")]))
        await chat.say("first")
        try Data("Dry humour.".utf8).write(to: chat.brain.soulFile)
        try Data("Anna.".utf8).write(to: chat.brain.meFile)
        await chat.say("second")
        #expect(chat.llm.requests.map { $0.system.contains("# How you are\nDry humour.\n\n# Who you are helping\nAnna.") } == [false, true])
    }

    @Test func aToolRoundRunsTheHandsAndTheModelGoesOn() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft")), .says("It is sent.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .stopped, actions: mailDone.actions, notes: mailDone.notes, app: mailDone.app)]
        #expect(await chat.say("send my draft") == 1)
        #expect(chat.hands?.tasks == ["send the draft"])
        // Text of successive rounds, in order, one space between.
        #expect(chat.screen.reply == "Opening Mail. It is sent.")

        let requests = chat.llm.requests
        #expect(requests.count == 2)
        #expect(requests[1].system == requests[0].system && requests[1].tools == requests[0].tools)
        #expect(requests[1].messages == [
            .user(chat.turn("send my draft")),
            .assistant(LLMAssistantTurn(text: "Opening Mail.", toolCalls: [useComputer("send the draft")])),
            .toolResults([LLMToolResult(id: "call-1", text: #"{"state":"stopped","actions":["Opening Mail","Pressing Send"],"notes":["The message is sent."],"app":"Mail"}"#)]),
        ])
    }

    /// The model puts most requests into words of its own. His hands have the user's beside them and answer all of those.
    @Test func whatTheHandsSayLastIsTheAnswerHoweverTheTaskWasPut() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("Open Mail and send the draft to Ana"))]))
        chat.hands?.outcomes = [mailDone]
        await chat.say("send my draft")
        #expect(chat.screen.reply == "Opening Mail. The message is sent." && chat.llm.requests.count == 1)
    }

    /// Of the coding agents and of what the user wrote about themselves his hands know nothing.
    @Test(arguments: ["open Mail and tell me which agent is waiting", "write to Anna that I am late"]) func whatOnlyTheChatKnowsItStillAnswers(words: String) async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("open Mail")), .says("Mail is open, and there is more.")]))
        try Data("Anna.".utf8).write(to: chat.brain.meFile)
        chat.hands?.outcomes = [mailDone]
        await chat.say(words)
        #expect(chat.screen.reply == "Mail is open, and there is more." && chat.llm.requests.count == 2)
    }

    /// Once he was done the model would only say once more how it ended.
    @Test func whatTheHandsSayLastIsTheAnswer() async throws {
        let both = LLMReply(turn: LLMAssistantTurn(text: "", toolCalls: [useComputer("send my draft", id: "a"), lookAtScreen(id: "b")]), stop: .toolUse)
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("Send my draft")), .calls("", useComputer("send my draft")), .says("Not sent."),
                                                  .reply(both, pieces: []), .says("Both.")]))
        chat.hands?.outcomes = [mailDone, HandsOutcome(state: .refused, notes: ["You said no."]), mailDone]
        await chat.say("Tishka, send my draft, please.")
        #expect(chat.screen.reply == "Opening Mail. The message is sent." && chat.llm.requests.count == 1)
        #expect(chat.brain.memory.history.last == .assistant("Opening Mail. The message is sent."))
        await chat.say("send my draft")
        #expect(chat.screen.reply == "Not sent." && chat.llm.requests.count == 3, "that there was a no is for the model to put into words")
        await chat.say("send my draft")
        #expect(chat.screen.reply == "Looking at the screen…\nBoth." && chat.hands?.looks == 1)
    }

    @Test func lookingAtTheScreenSendsThePictureBack() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", lookAtScreen()), .says("A terminal.")]))
        await chat.say("what's on my screen?")
        #expect(chat.llm.requests.last?.messages.last == .toolResults([LLMToolResult(id: "call-look", parts: [.jpeg(Data([0xFF, 0xD8, 0xFF, 0xE0]))])]))
        // The model wanted the picture: that it was taken is said, in the app's words and not in his.
        #expect(chat.screen.reply == "Looking at the screen…\nA terminal.")
        // The picture stays in its turn: memory is text.
        #expect(chat.brain.memory.history == [.user(chat.turn("what's on my screen?") + "\n\n<what_ran>\nlooked at the screen\n</what_ran>"), .assistant("A terminal.")])
    }

    @Test func aRoundWithoutWordsAddsNoStraySpace() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Looking.", lookAtScreen()), .calls("", lookAtScreen()), .says("Done looking.")]))
        await chat.say("look twice")
        #expect(chat.screen.reply == "Looking.\nLooking at the screen…\nDone looking.")
        #expect(chat.hands?.looks == 2)
    }

    /// A server may ask for anything, as often as it likes.
    @Test func ofManyCallsInOneReplyOnlyAFewAreCarriedOut() async throws {
        let looks = LLMReply(turn: LLMAssistantTurn(text: "", toolCalls: (0..<20).map { lookAtScreen(id: "c\($0)") }), stop: .toolUse)
        let chat = try Chat(ScriptedLLM(.claude, [.reply(looks, pieces: []), .says("Hi!")]))
        await chat.say("hi")
        #expect(chat.hands?.looks == 5)
        #expect(chat.screen.reply == "Looking at the screen…\nHi!")
        // Every call has its answer all the same, or the next request would be turned down.
        guard case .toolResults(let results)? = chat.llm.requests.last?.messages.last else { Issue.record("no results"); return }
        #expect(results.map(\.id) == looks.turn.toolCalls.map(\.id) && results.filter(\.isError).count == 15)
    }

    @Test func aReplyOfWhiteSpaceIsNoReply() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.says("\n\n  "), .says("Hello.")]))
        await chat.say("hello?")
        // No blank bubble, and nothing blank goes back to the model with the next message.
        #expect(chat.screen.events == [.heard("hello?"), .began, .text("I don't have an answer for that one."), .ended])
        #expect(chat.spoken.pieces == ["I don't have an answer for that one."])
        await chat.say("hello again")
        #expect(chat.llm.requests.last?.messages.dropFirst().first == .assistant("I don't have an answer for that one."))
    }

    @Test func whiteSpaceBesideAToolCallIsNotWhatHeSaid() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("\n", useComputer("send the draft")), .says(" ")]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
        await chat.say("send my draft")
        #expect(chat.screen.reply == "What I did: Opening Mail.")
    }

    @Test func aReplyStartsAtItsFirstWord() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.reply(LLMReply(turn: LLMAssistantTurn(text: "\n\nHello there."), stop: .end),
                                                         pieces: ["\n", "\n Hello", " there."])]))
        await chat.say("hi")
        #expect(chat.screen.events == [.heard("hi"), .began, .text("Hello"), .text(" there."), .ended])
        #expect(chat.brain.memory.history.last == .assistant("Hello there."))
    }

    /// The user picks another model in the menu while his hands are at it.
    @Test func aTurnStaysWithTheModelItBeganWith() async throws {
        let settings = SettingsStore(file: nil)
        settings.update { $0.provider = "apple" }
        let first = ScriptedLLM(.apple, [.calls("", useComputer("open Notes")), .says("Done.")]), other = ScriptedWire([])
        let chat = try Chat(first, through: LLMRouter(settings: settings, keys: try keys(), onDevice: first, transport: other))
        chat.hands?.whileRunning = { settings.update { $0.provider = "local" } }
        await chat.say("I need Notes")
        #expect(chat.hands?.tasks == ["open Notes"] && first.requests.count == 2 && other.requests.isEmpty)
        #expect(chat.screen.reply == "Done.")
    }

    @Test func fiveRoundsMayUseAToolAndTheSixthMustBeWords() async throws {
        let rounds = (1...5).map { ScriptedLLM.Step.calls("", useComputer("step \($0)", id: "call-\($0)")) }
        let chat = try Chat(ScriptedLLM(.claude, rounds + [.says("That is as far as I got.")]))
        #expect(await chat.say("keep going") == 1)
        #expect(chat.llm.requests.map(\.toolChoice) == [.auto, .auto, .auto, .auto, .auto, .none])
        #expect(chat.llm.requests.allSatisfy { $0.tools == ChatTools.all })   // the prefix under the thinking never changes
        #expect(chat.hands?.tasks == (1...5).map { "step \($0)" })
        #expect(chat.screen.reply == "That is as far as I got.")
    }

    @Test func aCallInTheSixthRoundIsNotRun() async throws {
        let rounds = (1...6).map { ScriptedLLM.Step.calls("", useComputer("step \($0)", id: "call-\($0)")) }
        let chat = try Chat(ScriptedLLM(.claude, rounds))
        chat.hands?.outcomes = (1...5).map { HandsOutcome(state: .done, actions: ["Did \($0)"]) }
        #expect(await chat.say("keep going") == 1)
        #expect(chat.hands?.tasks.count == 5)
        #expect(chat.llm.requests.count == 6)
        #expect(chat.screen.reply == "What I did: Did 1, Did 2, Did 3, Did 4, Did 5.")
    }

    @Test func aFailedToolDoesNotEndTheTurn() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("send it")), .says("Mail would not open, so nothing was sent.")]))
        chat.hands?.outcomes = [HandsOutcome(state: .failed, error: "Mail did not open.")]
        #expect(await chat.say("send it") == 1)
        #expect(chat.llm.requests.last?.messages.last == .toolResults([
            LLMToolResult(id: "call-1", text: #"{"state":"failed","actions":[],"notes":[],"error":"Mail did not open."}"#, isError: true)]))
        #expect(chat.screen.reply == "Mail would not open, so nothing was sent.")
    }

    // MARK: What he can do

    @Test func withoutHandsHeOnlyTalks() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("", useComputer("open Mail")), .says("unreached")]), hands: false)
        #expect(await chat.say("open Mail") == 1)
        let request = try #require(chat.llm.requests.first)
        #expect(request.tools.isEmpty)
        #expect(request.system == Persona.text(hands: false, soul: "", me: ""))
        // A call nobody offered is not run and not answered.
        #expect(chat.llm.requests.count == 1)
        #expect(chat.screen.reply == "I don't have an answer for that one.")
    }

    @Test func toolsNeedAModelThatTakesToolsAndPictures() async throws {
        for llm in [ScriptedLLM(.local, images: false, [.says("Hello."), .verdict(#"{"claim":"none","denied":false}"#)]),
                    ScriptedLLM(.apple, images: false, tools: false, [.says("Hello.")])] {
            let chat = try Chat(llm)
            await chat.say("hi")
            #expect(chat.asked.first?.tools.isEmpty == true)
            #expect(chat.asked.first?.system.contains("Here you can only talk") == true)
            #expect(chat.screen.reply == "Hello.")
        }
    }

    @Test func aModelThatCannotAnswerSaysWhy() async throws {
        let chat = try Chat(ScriptedLLM(.claude, problem: "I need a key to think. Add ANTHROPIC_API_KEY to ~/.tishka/.env."))
        #expect(await chat.say("hello?") == 1)
        #expect(chat.screen.events == [.heard("hello?"), .began, .text("I need a key to think. Add ANTHROPIC_API_KEY to ~/.tishka/.env."), .ended])
        #expect(chat.llm.requests.isEmpty)
        #expect(chat.brain.memory.history.isEmpty)
    }

    // MARK: Memory

    @Test func earlierTurnsAreReplayedAsText() async throws {
        let chat = try Chat(ScriptedLLM(.claude, [.calls("Opening Mail.", useComputer("send the draft")), .says("You asked me to send a draft.")]))
        chat.hands?.outcomes = [mailDone]
        await chat.say("send my draft")
        await chat.say("what did I ask?")
        let record = "hands, asked for \"send the draft\": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send"
        #expect(chat.llm.requests.last?.messages == [
            .user(chat.turn("send my draft") + "\n\n<what_ran>\n\(record)\n</what_ran>"),
            .assistant("Opening Mail. The message is sent."),
            .user(chat.turn("what did I ask?")),
        ])
        #expect(chat.brain.memory.ran == [record])
        #expect(chat.brain.memory.history.last == .assistant("You asked me to send a draft."))
    }

    @Test func theTwentyFirstTurnPushesOutTheOldest() async throws {
        let chat = try Chat(ScriptedLLM(.claude, (1...22).map { .says("answer \($0)") }))
        for turn in 1...22 { await chat.say("question \(turn)") }
        let last = try #require(chat.llm.requests.last?.messages)
        #expect(last.count == 41)   // twenty turns and this one
        #expect(last.first?.text.contains("question 2\n") == true)
        #expect(last.last == .user(chat.turn("question 22")))
    }
}
