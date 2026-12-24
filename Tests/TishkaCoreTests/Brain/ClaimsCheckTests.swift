import Foundation
import Testing
@testable import TishkaCore

@Suite struct ClaimsCheckTests {
    private let record = ["hands, asked for \"send the draft\": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send"]

    init() { scratchHome() }

    private func check(_ steps: [ScriptedLLM.Step], reply: String = "Sent it!", record: [String]? = nil,
                       earlier: [String] = []) async -> (unsupported: Bool, llm: ScriptedLLM) {
        let llm = ScriptedLLM(.local, steps)
        let unsupported = await ClaimsCheck.unsupported(reply, record: record ?? self.record, earlier: earlier, asked: "send the draft",
                                                        around: "Local time: noon", llm: llm)
        return (unsupported, llm)
    }

    @Test func aBlankReplyIsNotChecked() async {
        let (unsupported, llm) = await check([], reply: "  \n")
        #expect(!unsupported)
        #expect(llm.requests.isEmpty)
    }

    @Test func aReplyThatClaimsNothingStands() async {
        for verdict in [#"{"claim":"none","denied":false}"#, #"{"claim":"","denied":false}"#, #"{"claim":"None.","denied":false}"#,
                        #"{"claim":"No finished action","denied":false}"#, #"{"claim":"nothing was done"}"#] {
            let (unsupported, llm) = await check([.verdict(verdict)])
            #expect(!unsupported, "\(verdict)")
            #expect(llm.requests.count == 1)   // the record is not looked at
        }
    }

    @Test func aReplyThatSaysItWasNotDoneStands() async {
        // The judge says so itself: a claim with "not" in it is not taken for a denial by its wording.
        #expect(!(await check([.verdict(#"{"claim":"sent the email","denied":true}"#)], reply: "I couldn't send it.").unsupported))
        let mixed = await check([.verdict(#"{"claim":"sent it, not saved","denied":false}"#), .verdict(#"{"shown":false}"#)], reply: "Sent it, not saved.")
        #expect(mixed.unsupported)
        #expect(mixed.llm.requests.count == 2)
    }

    @Test func aClaimWithNothingOnRecordIsDoubtedWithoutASecondQuestion() async {
        let (unsupported, llm) = await check([.verdict(#"{"claim":"sent the email","denied":false}"#)], record: [])
        #expect(unsupported)
        #expect(llm.requests.count == 1)
    }

    @Test func theRecordDecides() async {
        #expect(!(await check([.verdict(#"{"claim":"sent the email","denied":false}"#), .verdict(#"{"shown":true}"#)]).unsupported))
        #expect(await check([.verdict(#"{"claim":"sent the email","denied":false}"#), .verdict(#"{"shown":false}"#)]).unsupported)
    }

    @Test func aVerdictInACodeFenceIsRead() async {
        let (unsupported, _) = await check([.verdict("```json\n{\"claim\":\"sent the email\",\"denied\":false}\n```"), .verdict("```\n{\"shown\": false}\n```")])
        #expect(unsupported)
    }

    @Test func troubleAskingLetsTheReplyStand() async {
        let claim = ScriptedLLM.Step.verdict(#"{"claim":"sent the email","denied":false}"#)
        let scripts: [[ScriptedLLM.Step]] = [
            [.verdict("I think it was sent.")],
            [.verdict(#"{"claim":5}"#)],
            [.verdict(#"{"finished":"sent"}"#)],
            [claim, .verdict(#"{"shown":"yes"}"#)],
            [claim, .verdict("")],
            [.fail(LLMError(kind: .rateLimited, provider: .local, message: "busy"))],
            [claim, .fail(LLMError(kind: .unreachable, provider: .local, message: "gone"))],
            [.fail(CancellationError())],
        ]
        for script in scripts { #expect(!(await check(script).unsupported)) }
    }

    @Test func theFirstQuestionGetsTheMomentTheUsersWordsAndTheReply() async throws {
        let (_, llm) = await check([.verdict(#"{"claim":"none","denied":false}"#)])
        let request = try #require(llm.requests.first)
        #expect(request.tier == .fast)
        #expect(request.maxTokens == 2000)   // room for a model that thinks first
        #expect(request.tools.isEmpty)
        #expect(request.system.hasPrefix("You read one reply written by a desktop assistant"))
        #expect(request.messages == [.user("Going on around the user:\nLocal time: noon\n\nThe user said:\nsend the draft\n\nThe assistant replied:\nSent it!")])
        #expect(try request.jsonSchema == json(#"{"type":"object","properties":{"claim":{"type":"string"},"denied":{"type":"boolean"}},"required":["claim","denied"],"additionalProperties":false}"#))
    }

    @Test func theSecondQuestionGetsTheRecordWithEarlierWorkMarked() async throws {
        let earlier = ["command \"next track\": Skipped."]
        let (_, llm) = await check([.verdict(#"{"claim":"sent the email","denied":false}"#), .verdict(#"{"shown":true}"#)], earlier: earlier)
        let request = try #require(llm.requests.last)
        #expect(request.system.hasPrefix("You check whether a log backs up a statement"))
        #expect(request.messages == [.user("""
            Log:
            Earlier:
            command "next track": Skipped.
            This request:
            hands, asked for "send the draft": done. looked at the screen. Steps that ran: Opening Mail, Pressing Send

            Statement:
            Sent it!
            (what it says was done: sent the email)
            """)])
        #expect(try request.jsonSchema == json(#"{"type":"object","properties":{"shown":{"type":"boolean"}},"required":["shown"],"additionalProperties":false}"#))

        // Only earlier work on record: the judge still sees that this request ran nothing.
        let (_, old) = await check([.verdict(#"{"claim":"sent the email","denied":false}"#), .verdict(#"{"shown":false}"#)], record: [], earlier: earlier)
        #expect(old.requests.last?.messages.first?.text.contains("This request:\nnothing\n\nStatement:") == true)
        let (_, noAround) = await (ScriptedLLM(.local, [.verdict(#"{"claim":"none","denied":false}"#)])).checked()
        #expect(noAround.requests.first?.messages == [.user("The user said:\nhi\n\nThe assistant replied:\nHello.")])
    }

    @Test func theDoubtKeepsTheReplyAndSaysWhatWasReallyDone() {
        #expect(ClaimsCheck.doubt("Sent it!", steps: []) == "I can't confirm this, nothing I just did shows it: “Sent it!”")
        #expect(ClaimsCheck.doubt("Sent it!", steps: (1...7).map { "step \($0)" })
            == "I can't confirm this. What I really did: step 3, step 4, step 5, step 6, step 7. My answer was: “Sent it!”")
    }
}

private extension ScriptedLLM {
    /// A check with nothing around it and nothing on record.
    func checked() async -> (Bool, ScriptedLLM) {
        (await ClaimsCheck.unsupported("Hello.", record: [], asked: "hi", llm: self), self)
    }
}
