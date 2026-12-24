import Foundation
import Testing
@testable import TishkaCore

/// A session that asked a question: what counts as the answer, and what is only work going on beside it.
extension HookMapperTests {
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

    @Test func theAskerMovingOnAnswersTheQuestion() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("rm -rf build"))
        // A call that ran beside it finishing changes nothing.
        #expect(Self.map(mapper, "PostToolUse", Self.edit("/a/b.swift")).isEmpty)
        // Denied, and on to something else.
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/c.swift")).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PostToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [false])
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

    @Test func aSubagentStartingAnswersTheRequestToStartOne() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", ["tool_name": "Agent", "tool_input": ["description": "look around"]])
        #expect(Self.map(mapper, "SubagentStart", ["agent_id": "a1"]).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [false])
    }

    @Test func theReminderRepeatsTheQuestion() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        #expect(Self.map(mapper, "Notification", ["notification_type": "permission_prompt"]).first?.text == "needs your OK: running swift test")
        #expect(Self.map(mapper, "Notification", ["notification_type": "permission_prompt"], session: "other").first?.text == "waiting for you")
        _ = Self.map(mapper, "PostToolUse", Self.bash("swift test"))
        #expect(Self.map(mapper, "Notification", ["notification_type": "agent_needs_input"]).first?.text == "waiting for you")
    }

    @Test(arguments: ["UserPromptSubmit", "Stop", "StopFailure", "Interrupt", "SessionEnd"])
    func theEndOfATurnForgetsTheQuestion(_ boundary: String) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        _ = Self.map(mapper, boundary)
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [false])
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
