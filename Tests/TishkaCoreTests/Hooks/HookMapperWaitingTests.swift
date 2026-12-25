import Foundation
import Testing
@testable import TishkaCore

/// A session that asked a question: what counts as the answer, and what is only work going on beside it.
extension HookMapperTests {
    static let bare = IslandEvent(session: "s1", agent: "Claude Code", project: "api")
    static func asking(_ text: String) -> IslandEvent { IslandEvent(session: "s1", mood: .needsYou, text: text, agent: "Claude Code", project: "api") }
    static func tool(_ name: String, _ input: JSONValue = [:]) -> JSONValue { ["tool_name": .string(name), "tool_input": input] }
    /// What a call of the main conversation carries that a permission request does not.
    static func call(_ id: String, _ fields: JSONValue) -> JSONValue {
        var fields = fields
        fields["tool_use_id"] = .string(id)
        return fields
    }

    @Test func aSubagentWorkingBesideAQuestionKeepsItWaiting() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))

        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [true])
        #expect(Self.map(mapper, "PostToolUse", Self.from("a1", Self.edit("/a/b.swift"))).isEmpty)       // nothing to show, nothing answered
        #expect(Self.map(mapper, "PostToolUseFailure", Self.from("a1", Self.bash("swift build"))).map(\.keepsWaiting) == [true])
        #expect(Self.map(mapper, "SubagentStart", ["agent_id": "a2"]).map(\.keepsWaiting) == [true])
        #expect(Self.map(mapper, "SubagentStop", ["agent_id": "a1"]).isEmpty)
        #expect(Self.map(mapper, "PostToolUse", Self.from("a1", Self.bash("swift test"))).map(\.keepsWaiting) == [true])     // a badge, still waiting

        // The call that was asked about has run: answered.
        #expect(Self.map(mapper, "PostToolUse", Self.bash("swift test")).map(\.keepsWaiting) == [false, false])
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [false])
    }

    @Test func theMainConversationWorkingBesideASubagentsQuestionKeepsItWaiting() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [true])
        // Its own PreToolUse, late: hooks are separate processes.
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.bash("npm install"))).map(\.keepsWaiting) == [true])
        // The subagent that asked is gone: so is its question.
        #expect(Self.map(mapper, "SubagentStop", ["agent_id": "a1"]).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [false])
    }

    /// Claude Code runs side by side only calls that change nothing. A command that asks runs alone: the next call, however soon it
    /// begins, means that the user said no, or that `claude -p` did without asking anybody.
    @Test func afterACallThatRunsAloneTheNextOneIsTheAnswer() {
        for asked in [Self.bash("git push"), Self.edit("/a/b.swift"), Self.tool("Write", ["file_path": "/a/b.swift"]),
                      Self.tool("Skill"), Self.tool("ExitPlanMode"), Self.tool("AskUserQuestion")] {
            for next in [Self.bash("npm test"), Self.edit("/a/c.swift"), Self.tool("Read", ["file_path": "/a/b.swift"]), Self.tool("Agent")] {
                let mapper = HookMapper()
                _ = Self.map(mapper, "PermissionRequest", asked)
                #expect(Self.map(mapper, "PreToolUse", asked).map(\.keepsWaiting) == [true])      // its own, overtaken by the question
                #expect(Self.map(mapper, "PreToolUse", next).map(\.keepsWaiting) == [false], "\(asked), \(next)")
                #expect(Self.map(mapper, "PostToolUse", Self.from("a1", next)).map(\.keepsWaiting).last == false)
            }
        }
    }

    /// A page to fetch, a search, a file outside the project: other calls of the same reply run beside those, and one with a long
    /// input begins many seconds later, when all of it has come in.
    @Test(arguments: [tool("WebFetch", ["url": "https://example.com/a"]), tool("WebSearch", ["query": "swift"]), tool("Read", ["file_path": "/etc/hosts"]),
                      tool("Agent"), tool("mcp__github__list_issues"), reading])
    func whatRunsBesideAQuestionDoesNotAnswerIt(_ asked: JSONValue) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", asked)
        for beside in [Self.tool("Agent", ["prompt": "a long one"]), Self.tool("Read", ["file_path": "/a/b.swift"]), Self.bash("cat notes.md")] {
            #expect(Self.map(mapper, "PreToolUse", beside).map(\.keepsWaiting) == [true])
            #expect(Self.map(mapper, "PostToolUse", beside).isEmpty)
        }
        // An edit waits until nothing else runs.
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PostToolBatch").isEmpty)
    }

    /// `cat ~/Downloads/a.txt` asks because of where the file is. Claude Code says so by offering a rule for `Read`.
    static let reading: JSONValue = ["tool_name": "Bash", "tool_input": ["command": "cat ~/Downloads/a.txt"], "permission_suggestions": [
        ["type": "addRules", "rules": [["toolName": "Read", "ruleContent": "//Users/me/Downloads/**"]], "behavior": "allow", "destination": "session"]]]

    @Test func aCommandThatDoesMoreThanReadRunsAlone() {
        let read: JSONValue = ["toolName": "Read", "ruleContent": "//tmp/**"], run: JSONValue = ["toolName": "Bash", "ruleContent": "npm test:*"]
        for offered: JSONValue in [.null, [], "x", [["type": "setMode", "mode": "acceptEdits"]], [["type": "addRules", "rules": [run]]],
                                   [["type": "addRules", "rules": [read]], ["type": "addRules", "rules": [run]]]] {
            let mapper = HookMapper()
            var asked = Self.bash("cat /tmp/a && npm test")
            asked["permission_suggestions"] = offered
            _ = Self.map(mapper, "PermissionRequest", asked)
            #expect(Self.map(mapper, "PreToolUse", Self.tool("Read")).map(\.keepsWaiting) == [false], "\(offered)")
        }
    }

    /// Refused with a comment, Claude reads the comment and goes on, and nothing says so but this.
    @Test func whenAllCallsOfAReplyAreThroughNoneOfThemAsks() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.tool("WebFetch", ["url": "https://example.com/a"]))
        _ = Self.map(mapper, "PermissionRequest", Self.tool("WebSearch"))
        #expect(Self.map(mapper, "PostToolBatch", Self.from("a1", [:])).isEmpty)                 // a subagent's reply, not the asker's
        #expect(Self.map(mapper, "PreToolUse", Self.tool("Read")).map(\.keepsWaiting) == [true])
        #expect(Self.map(mapper, "PostToolBatch", ["tool_calls": [["tool_name": "WebFetch"]]]) == [Self.bare])
        #expect(Self.map(mapper, "PostToolBatch").isEmpty)
        #expect(Self.map(mapper, "PreToolUse", Self.tool("Read")).map(\.keepsWaiting) == [false])
    }

    /// The same edit again is a new question, whether or not the Claude Code at hand said that the first was refused.
    @Test func askingAgainAboutTheSameCallIsANewQuestion() {
        let mapper = HookMapper()
        #expect(Self.map(mapper, "PermissionRequest", Self.edit("/a/b.swift")) == [Self.asking("needs your OK: editing b.swift")])
        _ = Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift"))
        #expect(Self.map(mapper, "PermissionRequest", Self.edit("/a/b.swift")) == [Self.bare, Self.asking("needs your OK: editing b.swift")])
        // It was one question, and one answer is enough.
        #expect(Self.map(mapper, "PostToolUse", Self.edit("/a/b.swift")) == [Self.bare])
    }

    @Test func anAnswerIsSaidBeforeWhatFollowsIt() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        let failed = Self.map(mapper, "PostToolUseFailure", Self.bash("swift test"))
        #expect(failed.count == 2)
        #expect(failed.first == IslandEvent(session: "s1", agent: "Claude Code", project: "api"))
        #expect(failed.last?.mood == .failed)

        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        let passed = Self.map(mapper, "PostToolUse", Self.bash("swift test"))
        #expect(passed.map(\.badge) == [nil, .clearFailures])

        _ = Self.map(mapper, "PermissionRequest", Self.edit("/a/b.swift"))
        #expect(Self.map(mapper, "PostToolUse", Self.edit("/a/b.swift")) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api")])
    }

    /// Some skills have a subagent run for them.
    @Test(arguments: ["Agent", "Skill"]) func aSubagentStartingAnswersTheRequestToStartOne(_ tool: String) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.tool(tool, ["description": "look around"]))
        #expect(Self.map(mapper, "SubagentStart", ["agent_id": "a1"]).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [false])
    }

    /// Claude Code repeats an unanswered prompt as a notification that does not say what is asked. Neither do we: the island knows already.
    @Test func theReminderDoesNotReplaceTheQuestion() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        #expect(Self.map(mapper, "Notification", ["notification_type": "permission_prompt"])
            == [IslandEvent(session: "s1", mood: .needsYou, agent: "Claude Code", project: "api")])
        // It is a reminder, not an answer.
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [true])
    }

    /// Several ask at once, and Claude Code puts their questions to the user one after the other. So does the island: each comes up when
    /// the one before it is settled, and as long as one is left, the session waits.
    @Test func oneQuestionAfterAnother() {
        let mapper = HookMapper()
        #expect(Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("ls"))) == [Self.asking("needs your OK: running ls")])
        // Said again rather than the new one, which the island would put in its place.
        #expect(Self.map(mapper, "PermissionRequest", Self.from("a2", Self.bash("npm install"))) == [Self.asking("needs your OK: running ls")])
        #expect(Self.map(mapper, "PermissionRequest", Self.from("a3", Self.bash("npm test"))) == [Self.asking("needs your OK: running ls")])
        #expect(Self.map(mapper, "PostToolUse", Self.from("a1", Self.bash("ls"))) == [Self.bare, Self.asking("needs your OK: running npm install")])
        // One that is not up yet can be settled too, say by a rule: the one that is stands.
        #expect(Self.map(mapper, "PostToolUse", Self.from("a3", Self.bash("npm test"))).map(\.keepsWaiting) == [true])      // its badge
        #expect(Self.map(mapper, "PermissionRequest", Self.from("a4", Self.bash("swift test"))).map(\.text) == ["needs your OK: running npm install"])
        // The next comes up after whatever says that this one is settled, and that has to come without `keepsWaiting`.
        let edit = Self.map(mapper, "PreToolUse", Self.from("a2", Self.edit("/a/b.swift")))
        #expect(edit.map(\.text) == ["editing b.swift", "needs your OK: running swift test"] && edit.map(\.keepsWaiting) == [false, false])
        #expect(Self.map(mapper, "SubagentStop", ["agent_id": "a4"]) == [Self.bare])
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/c.swift")).map(\.keepsWaiting) == [false])
    }

    @Test func theNextQuestionComesAfterWhatTheAnswerBrought() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        let failed = Self.map(mapper, "PostToolUseFailure", Self.bash("swift test"))
        #expect(failed.map(\.mood) == [nil, .failed, .needsYou] && failed.last?.text == "needs your OK: running npm install")
    }

    /// The same as the user sees it: a question shows for as long as one is open, and each one chimes when it comes up.
    @MainActor @Test func theIslandShowsWhatIsAskedNow() {
        let mapper = HookMapper(), now = Date(), island = Island(now: { now })
        var chimes = 0, effects = IslandEffects()
        effects.chime = { _ in chimes += 1 }
        island.effects = effects
        island.sounds = true
        /// What the island shows after an event: the question, or else what the session is up to.
        func shows(_ event: String, _ fields: JSONValue = [:]) -> String {
            for event in Self.map(mapper, event, fields) { island.post(event) }
            return island.snapshot.question?.text ?? island.recentActivity().map(\.state).joined()
        }
        let install = Self.bash("npm install"), remove = Self.bash("rm -rf build/cache")
        #expect(shows("UserPromptSubmit") == "working")
        #expect(shows("PermissionRequest", Self.from("a1", install)) == "needs your OK: running npm install")
        #expect(shows("PermissionRequest", Self.from("a2", remove)) == "needs your OK: running npm install")
        #expect(shows("PreToolUse", Self.edit("/a/b.swift")) == "needs your OK: running npm install")
        #expect(shows("StopFailure", Self.from("a3", ["agent_type": "Explore", "error": "rate_limit"])) == "needs your OK: running npm install")
        #expect(shows("Notification", ["notification_type": "permission_prompt"]) == "needs your OK: running npm install")
        #expect(chimes == 1)
        #expect(shows("PostToolUse", Self.from("a1", install)) == "needs your OK: running rm -rf cache")
        #expect(chimes == 2)
        #expect(shows("Interrupt") == "needs your OK: running rm -rf cache")
        #expect(shows("PostToolUse", Self.from("a2", remove)) == "working")
        #expect(shows("Stop") == "done")
    }

    /// Three searches look alike from here. One of them done is one answer, not three.
    @Test func oneAnswerSettlesOneQuestion() {
        let mapper = HookMapper(), search = Self.tool("WebSearch", ["query": "swift"])
        for _ in 0..<3 { _ = Self.map(mapper, "PermissionRequest", search) }
        #expect(Self.map(mapper, "PostToolUse", search) == [Self.bare, Self.asking("needs your OK: searching")])
        #expect(Self.map(mapper, "PostToolUseFailure", search).last == Self.asking("needs your OK: searching"))
        #expect(Self.map(mapper, "PostToolUse", search) == [Self.bare])

        // Of two subagents to start, one has started: that is one answer, though its call being over says it a second time.
        let agent = Self.tool("Agent")
        for _ in 0..<2 { _ = Self.map(mapper, "PermissionRequest", agent) }
        #expect(Self.map(mapper, "SubagentStart", ["agent_id": "a1"]).map(\.text) == ["calling in help", "needs your OK: calling in help"])
        #expect(Self.map(mapper, "PostToolUse", agent).isEmpty)
        #expect(Self.map(mapper, "SubagentStart", ["agent_id": "a2"]).map(\.keepsWaiting) == [false])
    }

    /// A search where Claude may read runs without a question, beside one that asks because it looks elsewhere.
    @Test(arguments: [("Grep", ["pattern": "a", "path": "/etc"], ["pattern": "a", "path": "src"]), ("Glob", ["pattern": "/etc/*.conf"], ["pattern": "*.swift"]),
                      ("LSP", ["filePath": "/etc/a.swift"], ["filePath": "a.swift"])] as [(String, JSONValue, JSONValue)])
    func theSameToolElsewhereIsNotTheAnswer(_ name: String, _ asked: JSONValue, _ other: JSONValue) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.tool(name, asked))
        #expect(Self.map(mapper, "PostToolUse", Self.tool(name, other)).isEmpty)
        #expect(Self.map(mapper, "PostToolUse", Self.tool(name, asked)) == [Self.bare])
    }

    static let helpers: JSONValue = ["background_tasks": [["id": "b1", "type": "shell", "status": "running", "command": "npm run dev"],
                                                          ["id": "a1", "type": "subagent", "status": "running", "agent_type": "Explore"]]]

    /// Subagents run in the background by default: the main conversation ends its turn while they work, and their reports start
    /// the next one. Neither answers what a subagent asked.
    @Test func theMainTurnEndingDoesNotAnswerASubagent() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PreToolUse", Self.call("t0", Self.tool("Skill")))                  // refused, which an older Claude Code does not say
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        #expect(Self.map(mapper, "Stop", Self.helpers)
            == [IslandEvent(session: "s1", mood: .working, text: "waiting for helpers", agent: "Claude Code", project: "api"), Self.asking("needs your OK: running npm install")])
        let report = Self.map(mapper, "UserPromptSubmit", ["prompt": "<task-notification>a2 is done</task-notification>"])
        #expect(report == [IslandEvent(session: "s1", mood: .listening, text: "on it", agent: "Claude Code", project: "api", newTurn: true, keepsWaiting: true)])
        // The main conversation's own question went with its turn: the subagent's was the last one.
        #expect(Self.map(mapper, "SubagentStop", ["agent_id": "a1", "agent_type": "Explore"]).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [false])
    }

    /// With nobody left at work, nobody is left to ask: a question that got no sign of an answer goes too.
    @Test(arguments: [("Stop", ["background_tasks": []]), ("SessionEnd", [:])] as [(String, JSONValue)])
    func whenAllIsDoneNothingIsAsked(_ end: String, _ fields: JSONValue) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        #expect(Self.map(mapper, end, fields) == Self.map(end, fields))
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [false])
    }

    /// Esc at the main conversation's question, or an error of the API: subagents in the background go on, and so does what they ask.
    /// The island lets go of its question at the end of a turn, so it is told again. An older Claude Code does not say who is at work.
    @Test(arguments: [("Interrupt", ["source": "user", "reason": "permission_denied"]), ("Interrupt", ["source": "user", "reason": "stop"]),
                      ("StopFailure", ["error": "rate_limit"]), ("Stop", ["background_tasks": [["type": "teammate"]]]), ("Stop", [:])] as [(String, JSONValue)])
    func aTurnCutShortLeavesTheQuestionsOfOthers(_ end: String, _ fields: JSONValue) {
        for asked in [Self.bash("git push"), Self.tool("Skill")] {                               // nobody runs for a skill that is still asked about
            let mapper = HookMapper(), over = Self.map(end, fields)
            #expect(over.count == 1)
            _ = Self.map(mapper, "PreToolUse", Self.call("t0", Self.tool("Skill")))
            _ = Self.map(mapper, "PostToolBatch")                                                // the user said no to that one
            _ = Self.map(mapper, "PreToolUse", Self.call("t1", Self.tool("Agent")))
            _ = Self.map(mapper, "PostToolUse", Self.call("t1", Self.tool("Agent")))             // at once: it runs in the background
            _ = Self.map(mapper, "PreToolUse", Self.call("t2", asked))
            _ = Self.map(mapper, "PermissionRequest", asked)
            _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
            #expect(Self.map(mapper, end, fields) == over + [Self.asking("needs your OK: running npm install")], "\(asked)")
            // The island let go of this one as well, though it had not been settled.
            #expect(Self.map(mapper, end, fields) == over + [Self.asking("needs your OK: running npm install")])
            #expect(Self.map(mapper, "PostToolUse", Self.from("a1", Self.bash("npm install"))) == [Self.bare])
            #expect(Self.map(mapper, end, fields) == over)
        }
    }

    /// Pages are fetched by a subagent the main conversation waits for. Esc at its question ends the turn and the subagent with it, and
    /// no `SubagentStop` says so. A Claude Code that sends no `Interrupt` says nothing at all until the next prompt.
    @Test(arguments: ["Interrupt", "UserPromptSubmit"]) func aSubagentThatIsWaitedForEndsWithTheTurn(_ end: String) {
        for broken in [false, true] {
            let mapper = HookMapper(), agent = Self.call("t1", Self.tool("Agent"))
            _ = Self.map(mapper, "PreToolUse", agent)
            _ = Self.map(mapper, "PreToolUse", Self.call("t2", Self.tool("Agent")))
            _ = Self.map(mapper, "PostToolUse", Self.call("t2", Self.tool("Agent")))
            _ = Self.map(mapper, "PostToolBatch", Self.from("a1", [:]))                          // its calls, not the one it runs for
            _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.tool("WebFetch", ["url": "https://example.com"])))
            if broken {
                var failed = agent
                failed["is_interrupt"] = true
                _ = Self.map(mapper, "PostToolUseFailure", failed)
            }
            #expect(Self.map(mapper, end) == Self.map(end))
            // The next turn waits for nobody.
            _ = Self.map(mapper, "PermissionRequest", Self.from("a2", Self.bash("npm install")))
            #expect(Self.map(mapper, "Interrupt").count == 2)
        }
    }

    /// What it was doing is over, what the session is doing is not: no "hit an error", and nobody else's question goes with it.
    @Test func aSubagentsErrorIsNotTheSessions() {
        let mapper = HookMapper(), failure: JSONValue = ["agent_type": "Explore", "error": "rate_limit"]
        #expect(Self.map(mapper, "StopFailure", Self.from("a1", failure)) == [Self.bare])
        _ = Self.map(mapper, "PermissionRequest", Self.bash("git push"))
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        #expect(Self.map(mapper, "StopFailure", Self.from("a1", failure)).isEmpty)
        #expect(Self.map(mapper, "PostToolUse", Self.bash("git push")) == [Self.bare])               // the last one: the subagent's went with it
        #expect(Self.map(mapper, "StopFailure", Self.from("a1", ["agent_type": "", "error": "rate_limit"])).isEmpty)
    }

    @Test(arguments: ["UserPromptSubmit", "Stop", "StopFailure", "Interrupt", "SessionEnd"])
    func theEndOfATurnForgetsTheQuestion(_ boundary: String) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        #expect(Self.map(mapper, boundary).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [false])
    }

    /// The tests were allowed in the terminal and run for minutes: only Claude Code's list can tell. Then a helper asks for something else.
    @Test func whatTheListHasSeenSettledIsNotShownAgain() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        for silent in [IslandEvent(session: "s1", mood: .needsYou), IslandEvent(session: "s1", name: "fix the login", keepsWaiting: true), IslandEvent(session: "s2", mood: .working)] {
            mapper.listSays(silent)
            #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [true], "\(silent)")
        }
        mapper.listSays(IslandEvent(session: "s1", mood: .working))
        #expect(Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("git push"))) == [Self.asking("needs your OK: running git push")])
    }

    @Test func questionsOfOtherSessionsDoNotMix() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"), session: "one")
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift")), session: "two").map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift")), session: "one").map(\.keepsWaiting) == [true])
    }

    @Test func onlySoManyQuestionsAreRemembered() {
        let mapper = HookMapper()
        for index in 0...HookMapper.questionLimit { _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"), session: "s\(index)") }
        let beside = Self.from("a1", Self.edit("/a/b.swift"))
        #expect(Self.map(mapper, "PreToolUse", beside, session: "s0").map(\.keepsWaiting) == [false])        // the oldest was forgotten
        #expect(Self.map(mapper, "PreToolUse", beside, session: "s1").map(\.keepsWaiting) == [true])
        #expect(Self.map(mapper, "PreToolUse", beside, session: "s\(HookMapper.questionLimit)").map(\.keepsWaiting) == [true])
    }

    @Test func manyThreadsAtOnce() async {
        let mapper = HookMapper()
        await withTaskGroup(of: Int.self) { group in
            for worker in 0..<8 {
                group.addTask {
                    var count = 0
                    for round in 0..<300 {
                        let session = "w\(worker)-\(round % 5)"
                        count += Self.map(mapper, "PermissionRequest", Self.bash("swift test"), session: session).count
                        count += Self.map(mapper, "PreToolUse", Self.from("a", Self.edit("/x/y.swift")), session: session).count
                        count += Self.map(mapper, "Stop", session: session).count
                    }
                    return count
                }
            }
            var total = 0
            for await count in group { total += count }
            #expect(total == 8 * 300 * 3)
        }
    }
}
