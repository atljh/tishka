import Foundation
import Testing
@testable import TishkaCore

@Suite struct HookMapperTests {
    /// One payload through a mapper; `fields` are added to the usual session and folder.
    static func map(_ mapper: HookMapper, _ event: String, _ fields: JSONValue = [:], session: String = "s1",
                    app: String? = nil, term: String? = nil) -> [IslandEvent] {
        var payload: JSONValue = ["hook_event_name": .string(event), "session_id": .string(session), "cwd": "/Users/me/secret/api"]
        for member in fields.members ?? [] { payload[member.key] = member.value }
        return mapper.events(for: payload, app: app, term: term)
    }

    /// The same through a mapper that remembers nothing.
    static func map(_ event: String, _ fields: JSONValue = [:], session: String = "s1", app: String? = nil, term: String? = nil) -> [IslandEvent] {
        map(HookMapper(), event, fields, session: session, app: app, term: term)
    }

    static func bash(_ command: String) -> JSONValue { ["tool_name": "Bash", "tool_input": ["command": .string(command)]] }
    static func edit(_ path: String) -> JSONValue { ["tool_name": "Edit", "tool_input": ["file_path": .string(path)]] }
    static func from(_ agent: String, _ fields: JSONValue) -> JSONValue {
        var fields = fields
        fields["agent_id"] = .string(agent)
        return fields
    }

    // MARK: One event each

    @Test func promptStartsATurn() {
        let events = Self.map("UserPromptSubmit", ["prompt": "make the header sticky"], app: "com.apple.Terminal", term: "Apple_Terminal")
        #expect(events == [IslandEvent(session: "s1", mood: .listening, text: "on it", agent: "Claude Code", project: "api",
                                       title: "make the header sticky", app: "com.apple.Terminal", newTurn: true)])
    }

    @Test func aSessionGoesByTheNameClaudeCodeGaveIt() {
        func prompt(_ fields: JSONValue) -> IslandEvent? { Self.map("UserPromptSubmit", fields).first }
        let named = prompt(["prompt": "do it", "session_title": "  Billing\nrewrite  "])
        #expect(named?.name == "Billing rewrite" && named?.title == "do it")
        #expect(prompt(["prompt": "do it", "session_title": ""])?.name == nil)
        #expect(prompt(["prompt": "do it", "session_title": 7])?.name == nil)
        #expect(prompt(["prompt": "<x>only a block</x>"])?.title == nil)
        #expect(prompt(["session_title": "deploy with token=abc123"])?.name == "deploy with token=***")
    }

    @Test func toolCallsBecomeShortLines() {
        #expect(Self.map("PreToolUse", Self.edit("/Users/me/secret/api/Sources/Island.swift"))
            == [IslandEvent(session: "s1", mood: .working, text: "editing Island.swift", agent: "Claude Code", project: "api")])
        #expect(Self.map("PreToolUse", Self.bash("swift test")).first?.text == "running swift test")
        #expect(Self.map("PreToolUse", ["tool_name": "ExitPlanMode"]).first?.text == "showing the plan")
        #expect(Self.map("PreToolUse", ["tool_name": "mcp__github__create_pull_request"]).first?.text == "create pull request")
        #expect(Self.map("PreToolUse", ["tool_name": 5]).first?.text == nil)
    }

    @Test func questionsNameWhatIsAsked() {
        let asked = Self.map("PermissionRequest", Self.bash("swift test"))
        #expect(asked == [IslandEvent(session: "s1", mood: .needsYou, text: "needs your OK: running swift test", agent: "Claude Code", project: "api")])
        #expect(Self.map("PermissionRequest", ["tool_name": "ExitPlanMode"]).first?.text == "needs your OK: the plan")
        #expect(Self.map("PermissionRequest", ["tool_name": "AskUserQuestion"]).first?.text == "has a question for you")
        #expect(Self.map("PermissionRequest").first?.text == "needs your OK")
        // In this mode Claude Code asks nobody: what is not allowed beforehand is refused.
        #expect(Self.map("PermissionRequest", ["tool_name": "Bash", "permission_mode": "dontAsk"]).isEmpty)
    }

    @Test func finishedToolsMoveOn() {
        #expect(Self.map("PostToolUse", Self.edit("/a/b.swift")) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api")])
        #expect(Self.map("PostToolUse", Self.bash("swift test")).first?.badge == .clearFailures)
        #expect(Self.map("PostToolUse", Self.bash("swift test")).first?.mood == nil)

        var created = Self.bash("gh pr create --fill")
        created["tool_response"] = ["stdout": "Creating pull request\nhttps://github.com/acme/api/pull/42\n", "stderr": ""]
        #expect(Self.map("PostToolUse", created).first?.badge == .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/acme/api/pull/42")))
        // Not an address GitHub would give: a number like that, a name like that.
        for path in ["acme/api/pull/9999999999", "acme/api/pull/99999999999999999999999", "\(String(repeating: "a", count: 40))/api/pull/1", "acme/\(String(repeating: "a", count: 101))/pull/1"] {
            created["tool_response"] = ["stdout": .string("https://github.com/" + path)]
            #expect(Self.map("PostToolUse", created).first?.badge == nil, "\(path)")
        }

        #expect(Self.map("PostToolUse", Self.bash("gh pr merge 19 --squash")).first?.merged == .init(number: 19))
        #expect(Self.map("PostToolUse", Self.bash("gh pr merge --squash")).first?.merged == .init(number: nil))
    }

    @Test func aFailedToolDoesNotEndTheTurn() {
        let failed = Self.map("PostToolUseFailure", Self.bash("swift build"))
        #expect(failed.first?.mood == .failed)
        #expect(failed.first?.text == "that didn't work")
        #expect(failed.first?.turnEnded == false)
        #expect(failed.first?.badge == .set(Badge(kind: .build, text: "Build failed")))
        #expect(Self.map("PostToolUseFailure", Self.bash("swift test")).first?.badge == .set(Badge(kind: .tests, text: "Tests failed")))
        #expect(Self.map("PostToolUseFailure", Self.bash("ls nope")).first?.badge == nil)
        // Tests that were broken off have not failed.
        var aborted = Self.bash("swift test")
        aborted["is_interrupt"] = true
        #expect(Self.map("PostToolUseFailure", aborted).first?.badge == nil)
    }

    @Test func turnsEnd() {
        #expect(Self.map("Stop") == [IslandEvent(session: "s1", mood: .done, text: "done", agent: "Claude Code", project: "api")])
        #expect(Self.map("StopFailure") == [IslandEvent(session: "s1", mood: .failed, text: "hit an error", agent: "Claude Code", project: "api", turnEnded: true)])
        #expect(Self.map("Interrupt", ["source": "user", "reason": "stop"]) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api", interrupted: true)])
        #expect(Self.map("SessionEnd", ["reason": "other"]) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api", sessionEnded: true)])
        for own in ["prompt_input_exit", "clear", "resume", "logout"] {   // the user was there: nothing is left to be seen
            #expect(Self.map("SessionEnd", ["reason": .string(own)])
                == [IslandEvent(session: "s1", agent: "Claude Code", project: "api", interrupted: true, sessionEnded: true)], "\(own)")
        }
    }

    /// The folder's name goes through the same sieve as everything else.
    @Test func theProjectIsMaskedAndCut() {
        #expect(HookMapper.project("/Users/me/token=abc") == "token=***")
        #expect(HookMapper.project(.string("/w/" + String(repeating: "папка", count: 40)))?.count == 60)
        #expect(HookMapper.project("/") == nil)
    }

    /// The turn is over, the work is not: "done" is said once, when it is true.
    @Test func helpersStillAtWorkMeanNotDone() {
        #expect(Self.map("Stop", Self.helpers)
            == [IslandEvent(session: "s1", mood: .working, text: "waiting for helpers", agent: "Claude Code", project: "api")])
        #expect(Self.map("Stop", ["background_tasks": [["type": "workflow", "name": "review"]]]).first?.mood == .working)
        // A server left running never ends, a schedule may be for tomorrow, and an older Claude Code says nothing at all.
        for fields: JSONValue in [["background_tasks": [["type": "shell"], ["type": "monitor"], ["type": "teammate"]], "session_crons": [["id": "c"]]],
                                  ["background_tasks": []], ["background_tasks": "x"], [:]] {
            #expect(Self.map("Stop", fields).first?.mood == .done, "\(fields)")
        }
    }

    @Test func aStopAfterOneThatWasRefusedMayNotBeTheEndEither() {
        for (fields, mayGoOn) in [(["stop_hook_active": true, "background_tasks": []], true), (["stop_hook_active": false, "background_tasks": []], false),
                                  (["stop_hook_active": true], false), (["stop_hook_active": true, "background_tasks": [["type": "monitor"]]], false)] as [(JSONValue, Bool)] {
            #expect(Self.map("Stop", fields).map(\.mayGoOn) == [mayGoOn], "\(fields)")
        }
    }

    @Test func subagents() {
        #expect(Self.map("SubagentStart", ["agent_id": "a1"]).first?.text == "calling in help")
        #expect(Self.map("SubagentStart", ["agent_id": "a1"]).first?.mood == .working)
        #expect(Self.map("SubagentStop", ["agent_id": "a1"]) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api")])
        #expect(Self.map("SubagentStop", ["agent_id": "a1", "agent_type": "Explore"]).count == 1)
        // Claude Code's own helpers (prompt suggestions, side questions) have no type: nobody's work moved on.
        #expect(Self.map("SubagentStop", ["agent_id": "a1", "agent_type": ""]).isEmpty)
    }

    @Test(arguments: ["permission_prompt", "elicitation_dialog", "elicitation_url_dialog", "quota_auto_resume_stale", ""])
    func notificationsThatWait(_ type: String) {
        #expect(Self.map("Notification", ["notification_type": .string(type), "message": "Claude needs your permission"])
            == [IslandEvent(session: "s1", mood: .needsYou, agent: "Claude Code", project: "api")])       // for what, it does not say
    }

    /// An MCP server's form was filled in: nobody waits any more, long before the tool is through.
    @Test(arguments: ["elicitation_response", "elicitation_complete"]) func anAnsweredFormMovesOn(_ type: String) {
        let mapper = HookMapper()
        #expect(Self.map(mapper, "Notification", ["notification_type": .string(type)]) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api")])
        // It says nothing about a permission somebody else is waiting for.
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        #expect(Self.map(mapper, "Notification", ["notification_type": .string(type)]).isEmpty)
    }

    @Test func otherNotificationsSayNothing() {
        for type in ["idle_prompt", "agent_completed", "auth_success", "quota_auto_resume_fired", "plugin_notification", "Permission_Prompt"] {
            #expect(Self.map("Notification", ["notification_type": .string(type)]).isEmpty, "\(type)")
        }
        #expect(Self.map("Notification", ["notification_type": 7]).isEmpty)
        #expect(Self.map("Notification", ["notification_type": true]).isEmpty)
        #expect(Self.map("Notification", ["notification_type": .null]).count == 1)
        #expect(Self.map("Notification").count == 1)
    }

    @Test func theDanceBelongsToNobody() {
        #expect(HookMapper().events(for: ["hook_event_name": "TishkaDance", "session_id": "s1", "cwd": "/w/api"], app: "com.apple.Terminal", term: nil)
            == [IslandEvent(mood: .dance, text: "dance break!")])
    }

    @Test func whatIsNotAnEventGivesNothing() {
        let mapper = HookMapper()
        for name in ["SessionStart", "PreCompact", "stop", "BobDance", "", "PermissionDenied", "PostToolBatch"] {
            #expect(Self.map(mapper, name).isEmpty, "\(name)")
        }
        for payload: JSONValue in [[:], [1, 2], "Stop", 5, .null, ["hook_event_name": 5, "session_id": "s"], ["hook_event_name": ["Stop"], "session_id": "s"]] {
            #expect(mapper.events(for: payload, app: nil, term: nil).isEmpty)
        }
    }

    // MARK: Whose event

    @Test(arguments: ["", "hands", "ambient", "agent:codex:1f", "has space", "tab\there", "line\nbreak", "юникод", String(repeating: "x", count: 129)])
    func sessionIdsWeDoNotTake(_ id: String) {
        #expect(Self.map("Stop", session: id).isEmpty)
        #expect(Self.map("PermissionRequest", Self.bash("ls"), session: id).isEmpty)
    }

    @Test func sessionIdMustBeAString() {
        for id: JSONValue in [5, true, .null, ["s"], ["id": "s"]] {
            #expect(HookMapper().events(for: ["hook_event_name": "Stop", "session_id": id], app: nil, term: nil).isEmpty)
        }
        #expect(HookMapper().events(for: ["hook_event_name": "Stop"], app: nil, term: nil).isEmpty)
        #expect(Self.map("Stop", session: "c347a142-9d1c-4a8f-b4a2-0d6a3c1e5f77").count == 1)
        #expect(Self.map("Stop", session: String(repeating: "x", count: 128)).count == 1)
    }

    @Test func theAppComesFromTheBundleIdOrTheTerminal() {
        func app(_ header: String?, _ term: String?) -> String? { Self.map("Stop", app: header, term: term).first?.app }
        #expect(app("com.apple.Terminal", "Apple_Terminal") == "com.apple.Terminal")
        #expect(app(" com.googlecode.iterm2 ", nil) == "com.googlecode.iterm2")
        #expect(app(nil, "iTerm.app") == "iTerm.app")
        #expect(app("", "vscode") == "vscode")
        #expect(app("not a bundle id", "WezTerm") == "WezTerm")
        #expect(app("com.exämple.app", nil) == nil)
        #expect(app(nil, "evil\u{1B}[31m") == nil)
        #expect(app(nil, "/Applications/Evil.app") == nil)
        #expect(app(nil, String(repeating: "t", count: 65)) == nil)
        #expect(app(nil, nil) == nil)
    }

    @Test func theProjectIsAFolderNameNeverAPath() {
        func project(_ cwd: JSONValue) -> String? { Self.map("Stop", ["cwd": cwd]).first?.project }
        #expect(project("/Users/me/secret/Tishka") == "Tishka")
        #expect(project("C:\\work\\proj\\") == "proj")
        #expect(project("/") == nil)
        #expect(project("") == nil)
        #expect(project(5) == nil)
        #expect(project("/w/line\nbreak\u{202E}") == "line break")
        #expect(project(.string("/w/" + String(repeating: "n", count: 500)))?.count == 60)
        #expect(project("/w/shop/.claude/worktrees/v0.1/web") == "shop", "as Claude Code's own list has it")
        #expect(HookMapper.project("/Users/me/", home: "/Users/me") == "~")
    }

    /// Nothing of the raw input travels: no path, no file content, no command output, no assistant text.
    @Test func rawInputStaysBehind() {
        let secret = "TOP-SECRET-CONTENT"
        let payloads: [(String, JSONValue)] = [
            ("PreToolUse", ["tool_name": "Write", "tool_input": ["file_path": "/Users/me/secret/api/notes.txt", "content": .string(secret)]]),
            ("PostToolUse", ["tool_name": "Read", "tool_input": ["file_path": "/Users/me/secret/api/a.txt"], "tool_response": ["file": ["content": .string(secret)]]]),
            ("PostToolUse", ["tool_name": "Bash", "tool_input": ["command": "swift test"], "tool_response": ["stdout": .string(secret)]]),
            ("PostToolUseFailure", ["tool_name": "Bash", "tool_input": ["command": "swift test"], "error": .string(secret)]),
            ("Stop", ["last_assistant_message": .string(secret), "transcript_path": "/Users/me/secret/t.jsonl"]),
            ("Notification", ["message": .string(secret), "title": .string(secret)]),
            ("PreToolUse", ["tool_name": "Grep", "tool_input": ["pattern": .string(secret), "path": "/Users/me/secret"]]),
            ("PreToolUse", ["tool_name": "mcp__db__query", "tool_input": ["sql": .string(secret)]]),
        ]
        for (name, fields) in payloads {
            let events = Self.map(name, fields)
            #expect(!events.isEmpty, "\(name)")
            for event in events {
                let shown = [event.text, event.title, event.project, event.meta, event.app, event.badge.map { "\($0)" }].compactMap { $0 }.joined(separator: "\n")
                #expect(!shown.contains(secret) && !shown.contains("/Users") && !shown.contains("secret"), "\(name): \(shown)")
            }
        }
    }

    // MARK: Lines

    @Test func longNamesAreCut() {
        let long = String(repeating: "n", count: 90) + ".swift"
        #expect(Self.map("PreToolUse", Self.edit("/a/" + long)).first?.text == "editing " + String(repeating: "n", count: 40) + "…")
        #expect(Self.map("PreToolUse", ["tool_name": .string(String(repeating: "Tool", count: 80))]).first?.text?.count == 41)
        let command = Self.map("PreToolUse", Self.bash(String(repeating: "word ", count: 100_000))).first?.text
        #expect(command == "running word word word word word wor…")
    }

    @Test func webFetchShowsOnlyTheHost() {
        func line(_ url: String) -> String? { Self.map("PreToolUse", ["tool_name": "WebFetch", "tool_input": ["url": .string(url)]]).first?.text }
        #expect(line("https://user:pw@Docs.Example.com:8443/a/b?token=abc#x") == "reading docs.example.com")
        #expect(line("javascript:alert(1)") == "reading the web")
        #expect(line("https://" + String(repeating: "a", count: 5_000) + ".com/") == "reading the web")
    }

    @Test func mergedNumbers() {
        #expect(BashResult.mergedNumber(" 19 --merge") == 19)
        #expect(BashResult.mergedNumber(" --squash 2>") == nil)
        #expect(BashResult.mergedNumber(" --subject 'Release 2 things' --body \"3 fixes\" 7") == 7)
        #expect(BashResult.mergedNumber(" https://github.com/o/r/pull/42/files") == 42)
        #expect(BashResult.mergedNumber(" https://github.com/o/r/pull/42x") == nil)
        #expect(BashResult.mergedNumber(" 12345678901234567890") == nil)
        #expect(BashResult.mergedNumber(" ٤٢") == nil)
        #expect(BashResult.mergedNumber("") == nil)
    }
}
