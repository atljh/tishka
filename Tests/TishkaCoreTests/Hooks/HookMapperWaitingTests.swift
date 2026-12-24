import Foundation
import Testing
@testable import TishkaCore

/// A clock a test moves by hand.
final class HookTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time: TimeInterval = 1_000
    var now: TimeInterval { lock.lock(); defer { lock.unlock() }; return time }
    func pass(_ seconds: TimeInterval) { lock.lock(); time += seconds; lock.unlock() }
}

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
        let clock = HookTestClock(), mapper = HookMapper(uptime: { clock.now })
        _ = Self.map(mapper, "PermissionRequest", Self.bash("rm -rf build"))
        // Calls made in the same breath run beside it: the hook of one may come in after the question of another.
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [true])
        clock.pass(0.9)
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/d.swift")).map(\.keepsWaiting) == [true])
        // One of them finishing changes nothing either.
        #expect(Self.map(mapper, "PostToolUse", Self.edit("/a/b.swift")).isEmpty)
        // Denied, and on to something else.
        clock.pass(2)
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

    /// Claude Code repeats an unanswered prompt as a notification that does not say what is asked. Neither do we: the island knows already.
    @Test func theReminderDoesNotReplaceTheQuestion() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        #expect(Self.map(mapper, "Notification", ["notification_type": "permission_prompt"])
            == [IslandEvent(session: "s1", mood: .needsYou, agent: "Claude Code", project: "api")])
        // It is a reminder, not an answer.
        #expect(Self.map(mapper, "PreToolUse", Self.from("a1", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [true])
    }

    /// Several subagents ask at once: as long as one of them waits, the session does.
    @Test func everyQuestionHasToBeAnswered() {
        let clock = HookTestClock(), mapper = HookMapper(uptime: { clock.now })
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        _ = Self.map(mapper, "PermissionRequest", Self.from("a2", Self.bash("npm test")))
        _ = Self.map(mapper, "PermissionRequest", Self.from("a3", Self.bash("npm run lint")))
        clock.pass(5)
        // The later one is answered first; the earlier one is not forgotten over it.
        #expect(Self.map(mapper, "PostToolUse", Self.from("a2", Self.bash("npm test"))).map(\.keepsWaiting) == [true])       // its badge
        #expect(Self.map(mapper, "PreToolUse", Self.from("a3", Self.edit("/a/b.swift"))).map(\.keepsWaiting) == [true])
        #expect(Self.map(mapper, "PostToolUse", Self.from("a1", Self.bash("npm install"))) == [IslandEvent(session: "s1", agent: "Claude Code", project: "api")])
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/c.swift")).map(\.keepsWaiting) == [false])
    }

    static let helpers: JSONValue = ["background_tasks": [["id": "b1", "type": "shell", "status": "running", "command": "npm run dev"],
                                                          ["id": "a1", "type": "subagent", "status": "running", "agent_type": "Explore"]]]

    /// Subagents run in the background by default: the main conversation ends its turn while they work, and their reports start
    /// the next one. Neither answers what a subagent asked.
    @Test func theMainTurnEndingDoesNotAnswerASubagent() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        #expect(Self.map(mapper, "Stop", Self.helpers)
            == [IslandEvent(session: "s1", mood: .working, text: "waiting for helpers", agent: "Claude Code", project: "api", keepsWaiting: true)])
        let report = Self.map(mapper, "UserPromptSubmit", ["prompt": "<task-notification>a2 is done</task-notification>"])
        #expect(report == [IslandEvent(session: "s1", mood: .listening, text: "on it", agent: "Claude Code", project: "api", newTurn: true, keepsWaiting: true)])
        // The main conversation's own question went with its turn: the subagent's was the last one.
        #expect(Self.map(mapper, "SubagentStop", ["agent_id": "a1", "agent_type": "Explore"]).map(\.keepsWaiting) == [false])
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [false])
    }

    /// With nobody left at work, nobody is left to ask: a question that got no sign of an answer goes too.
    @Test func whenAllIsDoneNothingIsAsked() {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.from("a1", Self.bash("npm install")))
        #expect(Self.map(mapper, "Stop", ["background_tasks": []]) == [IslandEvent(session: "s1", mood: .done, text: "done", agent: "Claude Code", project: "api")])
        #expect(Self.map(mapper, "PreToolUse", Self.edit("/a/b.swift")).map(\.keepsWaiting) == [false])
    }

    @Test(arguments: ["UserPromptSubmit", "Stop", "StopFailure", "Interrupt", "SessionEnd"])
    func theEndOfATurnForgetsTheQuestion(_ boundary: String) {
        let mapper = HookMapper()
        _ = Self.map(mapper, "PermissionRequest", Self.bash("swift test"))
        #expect(Self.map(mapper, boundary).map(\.keepsWaiting) == [false])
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
