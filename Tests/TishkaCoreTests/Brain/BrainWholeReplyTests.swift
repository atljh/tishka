import Foundation
import Testing
@testable import TishkaCore

/// The chat loop with a model that answers whole (Gemini, a local server): nothing shows before
/// the claims check has read it.
@Suite @MainActor struct BrainWholeReplyTests {
    private let noClaim = ScriptedLLM.Step.verdict(#"{"claim":"none","denied":false}"#)
    private let claim = ScriptedLLM.Step.verdict(#"{"claim":"sent the email","denied":false}"#)
    private let shown = ScriptedLLM.Step.verdict(#"{"shown":true}"#)
    private let notShown = ScriptedLLM.Step.verdict(#"{"shown":false}"#)
    /// Without a word of his hands about it, or that would be the answer.
    private let mailDone = HandsOutcome(state: .done, actions: ["Opening Mail", "Pressing Send"])
    private let turnedDown = LLMError(kind: .other, provider: .local, status: 400, message: "Something broke on your local model's side (400).")

    @Test func aReplyIsCheckedThenShownInOnePiece() async throws {
        let chat = try Chat(ScriptedLLM(.gemini, [.says("Two agents are busy."), noClaim]))
        #expect(await chat.say("who is working?") == 1)
        #expect(chat.screen.events == [.heard("who is working?"), .began, .text("Two agents are busy."), .ended])
        #expect(chat.asked.count == 1 && chat.checks.count == 1)
        // The check is asked about this reply, with the moment and the user's words.
        #expect(chat.checks.first?.messages == [.user("Going on around the user:\n\(chat.now())\n\nThe user said:\nwho is working?\n\nThe assistant replied:\nTwo agents are busy.")])
        #expect(chat.brain.memory.history.last == .assistant("Two agents are busy."))
    }

    @Test func aClaimWithNothingOnRecordIsShownWithTheDoubt() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.says("I've sent the email."), claim]))
        await chat.say("send the email")
        let doubted = "I can't confirm this, nothing I just did shows it: “I've sent the email.”"
        #expect(chat.screen.reply == doubted)
        // The doubt, not the bare claim, is what he remembers saying.
        #expect(chat.brain.memory.history.last == .assistant(doubted))
        #expect(chat.checks.count == 1)
    }

    @Test func aClaimTheRecordShowsIsLeftAlone() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send the email")), .says("Sent it."), claim, shown]))
        chat.hands?.outcomes = [mailDone]
        await chat.say("send her the email")
        #expect(chat.screen.reply == "Sent it.")
        #expect(chat.checks.last?.messages.first?.text.contains(
            "This request:\nhands, asked for \"send the email\": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send\n\nStatement:\nSent it.") == true)
    }

    @Test func aClaimTheRecordDoesNotShowSaysWhatWasReallyDone() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send the email")), .says("Sent it."), claim, notShown]))
        chat.hands?.outcomes = [HandsOutcome(state: .done, actions: ["Opening Mail"])]
        await chat.say("send the email")
        #expect(chat.screen.reply == "I can't confirm this. What I really did: Opening Mail. My answer was: “Sent it.”")
    }

    @Test func afterAFailedToolAFalseClaimBecomesTheToolsError() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send the email")), .says("Sent it."), claim, notShown]))
        chat.hands?.outcomes = [HandsOutcome(state: .failed, error: "Mail did not open.")]
        #expect(await chat.say("send the email") == 1)
        #expect(chat.screen.reply == "I couldn't finish that. Mail did not open.")
    }

    @Test func earlierWorkIsOnTheRecordButMarkedAsEarlier() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send the email")), .says("Sent it."), claim, shown,
                                                 .says("I sent another one."), claim, notShown]))
        chat.hands?.outcomes = [mailDone]
        await chat.say("send her the email")
        await chat.say("and again")
        #expect(chat.checks.last?.messages.first?.text.hasPrefix(
            "Log:\nEarlier:\nhands, asked for \"send the email\": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send\nThis request:\nnothing\n\nStatement:") == true)
        #expect(chat.screen.reply == "I can't confirm this, nothing I just did shows it: “I sent another one.”")
    }

    @Test func theOpeningLineShowsAtOnceAndLaterAsidesWait() async throws {
        let chat = try Chat(ScriptedLLM(.gemini, [.calls("On it.", useComputer("part one", id: "c1")),
                                                  .calls("Now the second part.", useComputer("part two", id: "c2")),
                                                  .calls("Nearly there.", lookAtScreen()), .says(""), noClaim]))
        #expect(await chat.say("do both") == 1)
        // The plan before the first tool is shown unchecked; with no final answer, the newest aside is the answer.
        #expect(chat.screen.events == [.heard("do both"), .began, .text("On it."), .text("\nLooking at the screen…\n"), .text("Nearly there."), .ended])
        #expect(chat.checks.count == 1)
        #expect(chat.checks.first?.messages.first?.text.hasSuffix("The assistant replied:\nNearly there.") == true)
        #expect(chat.brain.memory.history.last == .assistant("On it. Nearly there."))
    }

    @Test func withNothingToSayHeSaysWhatHappened() async throws {
        let did = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send it")), .says("")]))
        did.hands?.outcomes = [HandsOutcome(state: .done, actions: (1...7).map { "step \($0)" })]
        await did.say("send it")
        #expect(did.screen.reply == "What I did: step 3, step 4, step 5, step 6, step 7.")
        #expect(did.checks.isEmpty)

        let failed = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send it")), .says("  ")]))
        failed.hands?.outcomes = [HandsOutcome(state: .failed, actions: ["Opening Mail"], error: "Mail did not open.")]
        await failed.say("send it")
        #expect(failed.screen.reply == "I couldn't finish that. Mail did not open.")

        let nothing = try Chat(ScriptedLLM(.local, [.says("")]))
        await nothing.say("hm?")
        #expect(nothing.screen.reply == "I don't have an answer for that one.")
    }

    @Test func onlyTheLatestToolsErrorCounts() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.calls("", useComputer("first try", id: "c1")), .calls("", useComputer("second try", id: "c2")),
                                                 .says("Sent it."), claim, notShown]))
        chat.hands?.outcomes = [HandsOutcome(state: .failed, error: "Mail did not open."), HandsOutcome(state: .done, actions: ["Opening Mail"])]
        await chat.say("send it")
        #expect(chat.screen.reply == "I can't confirm this. What I really did: Opening Mail. My answer was: “Sent it.”")
    }

    @Test func theSixthRoundIsAskedForWordsOnly() async throws {
        let rounds = (1...5).map { ScriptedLLM.Step.calls("", lookAtScreen(id: "c\($0)")) }
        let chat = try Chat(ScriptedLLM(.local, rounds + [.says("A terminal."), noClaim]))
        await chat.say("keep looking")
        #expect(chat.asked.map(\.toolChoice) == [.auto, .auto, .auto, .auto, .auto, .none])
        #expect(chat.hands?.looks == 5)
        #expect(chat.screen.reply == "Looking at the screen…\nA terminal.")
    }

    @Test func whatALocalServerTurnsDownIsAskedAgainWithoutTheConversation() async throws {
        for kind in [LLMError.Kind.other, .tooLong] {   // it did not fit, whether the server says so or not
            var error = turnedDown
            error.kind = kind
            let chat = try Chat(ScriptedLLM(.local, [.calls("", useComputer("send the email")), .says("Sent it."), claim, shown,
                                                     .fail(error), .says("Yes, I sent it."), claim, shown]))
            chat.hands?.outcomes = [mailDone]
            await chat.say("send her the email")
            #expect(await chat.say("did you send it?") == 1)
            #expect(chat.screen.reply == "Yes, I sent it.")
            // What was said is left behind, for good. What his hands did is not: he would deny it and do it twice.
            let deeds: [LLMMessage] = [
                .user("(what was said here is gone)\n\n<what_ran>\nhands, asked for \"send the email\": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send\n</what_ran>"),
                .assistant("(done)"),
            ]
            #expect(chat.asked.last?.messages == deeds + [.user(chat.turn("did you send it?"))])
            #expect(chat.brain.memory.history == deeds + [
                .user(chat.turn("did you send it?") + "\n\n<what_ran>\nnothing\n</what_ran>"), .assistant("Yes, I sent it."),
            ])
        }
    }

    @Test func withNoConversationToLeaveItIsAskedOnce() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.fail(turnedDown)]))
        #expect(await chat.say("hello") == 1)
        #expect(chat.screen.reply == turnedDown.message && chat.asked.count == 1)
    }

    @Test func aConversationThatWasNotTheTroubleIsKept() async throws {
        // It turns the message down without the conversation too; and a cloud provider's 400 means something else.
        for (provider, asked) in [(LLMProviderID.local, 3), (.gemini, 2)] {
            var error = turnedDown
            error.provider = provider
            let chat = try Chat(ScriptedLLM(provider, [.says("One."), noClaim, .fail(error)] + (asked == 3 ? [.fail(error)] : [])))
            await chat.say("first")
            #expect(await chat.say("second") == 1)
            #expect(chat.screen.reply == error.message && chat.asked.count == asked)
            #expect(chat.brain.memory.history.map(\.text) == [
                chat.turn("first") + "\n\n<what_ran>\nnothing\n</what_ran>", "One.",
                chat.turn("second") + "\n\n<what_ran>\nnothing\n</what_ran>", "(something broke before I could answer)",
            ])
        }
    }

    @Test func aCheckThatCannotBeMadeLetsTheReplyThrough() async throws {
        let chat = try Chat(ScriptedLLM(.local, [.says("I've sent the email."), .fail(LLMError(kind: .rateLimited, provider: .local, message: "busy"))]))
        #expect(await chat.say("send the email") == 1)
        #expect(chat.screen.reply == "I've sent the email.")
    }
}
