import Foundation
import Testing
@testable import TishkaCore

/// `fire` and `demo`: sample payloads through a real socket in a temporary folder.
extension CLITests {
    // MARK: fire

    @Test func fireSendsASample() throws {
        let fixture = try HookTestServer()
        #expect(run("fire", "done", socket: fixture.socket) == 0)
        #expect(run("fire", "typing", "--session", "s9", "--project", "api", socket: fixture.socket) == 0)
        #expect(run("fire", "--project", "web", "Notification", socket: fixture.socket) == 0)
        #expect(run("fire", "dance", socket: fixture.socket) == 0)
        #expect(output.printed == "Stop -> 200 {}\nPreToolUse -> 200 {}\nNotification -> 200 {}\nTishkaDance -> 200 {}")
        #expect(fixture.wait(for: 4))
        #expect(fixture.events == [
            IslandEvent(session: "fire-session", mood: .done, text: "done", agent: "Claude Code", app: "com.apple.Terminal"),
            IslandEvent(session: "s9", mood: .working, text: "editing Header.tsx", agent: "Claude Code", project: "api", app: "com.apple.Terminal"),
            IslandEvent(session: "fire-session", mood: .needsYou, text: "waiting for you", agent: "Claude Code", project: "web", app: "com.apple.Terminal"),
            IslandEvent(mood: .dance, text: "dance break!"),
        ])
    }

    @Test func fireSaysWhatItDoesNotUnderstand() throws {
        let fixture = try HookTestServer()
        for arguments in [["fire"], ["fire", "nonsense"], ["fire", "done", "extra"], ["fire", "done", "--session"], ["fire", "done", "--loud"],
                          ["fire", "done", "--session", "has space"], ["fire", "done", "--session", "hands"], ["fire", "done", "--session", ""],
                          ["fire", "PostToolUse"], ["fire", "idle"]] {
            let output = HookTestOutput()
            var context = context(socket: fixture.socket)
            context.out = output.out
            context.err = output.err
            #expect(CLI.run(arguments, extra: [:], in: context) == 2, "\(arguments)")
            #expect(output.printed.isEmpty && output.complained.hasPrefix("Usage: tishka fire <event>") && output.complained.contains("needs_attention"))
        }
        #expect(fixture.settle())
        #expect(fixture.events.count == 1)                          // nothing but the marker got through
    }

    @Test func fireAndDemoNeedTheApp() {
        #expect(run("fire", "done") == 1)
        #expect(run("demo") == 1)
        #expect(output.printed.isEmpty)
        #expect(output.complained.components(separatedBy: "\n") == Array(repeating: "Tishka is not running: nothing answers at \(CLI.shown(folder.file("hook.sock"))). Start him first.", count: 2))
        #expect(output.slept.isEmpty)
    }

    /// Spec 7: what each sample becomes, with the reference's wording where it is ours too.
    @Test func everySampleBecomesItsEvent() throws {
        func event(_ name: String) throws -> IslandEvent? {
            let payload = try #require(CLI.sample(name, session: "fire-session", project: nil))
            let events = HookMapper().events(for: payload, app: nil, term: nil)
            #expect(events.count == 1, "\(name)")
            return events.first
        }
        let expected: [(String, Mood?, String?)] = [
            ("listening", .listening, "on it"), ("reading", .working, "reading Header.tsx"), ("searching", .working, "searching"),
            ("typing", .working, "editing Header.tsx"), ("running", .working, "running npm run test -- --watch=fals…"), ("thinking", .working, "todo write"),
            ("error", .failed, "that didn't work"), ("needs_attention", .needsYou, "needs your OK: running"), ("done", .done, "done"),
            ("failed_turn", .failed, "hit an error"), ("dance", .dance, "dance break!"), ("subagent_start", .working, "calling in help"),
            ("subagent_stop", nil, nil), ("session_end", nil, nil), ("interrupt", nil, nil), ("notification", .needsYou, "waiting for you"),
        ]
        #expect(expected.map(\.0) == CLI.samples.map(\.name))
        for (name, mood, text) in expected {
            let event = try event(name)
            #expect(event?.mood == mood && event?.text == text, "\(name)")
            #expect(event?.session == (name == "dance" ? nil : "fire-session"), "\(name)")
        }
        #expect(try event("listening")?.title == "make the header sticky")
        #expect(try event("failed_turn")?.turnEnded == true && event("error")?.turnEnded == false)
        #expect(try event("session_end")?.sessionEnded == true && event("interrupt")?.interrupted == true)
        // A mood's name or a hook's own name leads to the same samples.
        for (alias, name) in CLI.aliases {
            #expect(CLI.samples.contains { $0.name == name }, "\(alias)")
            #expect(CLI.sample(alias, session: "s", project: nil) == CLI.sample(name, session: "s", project: nil))
        }
        #expect(CLI.sample("Notification", session: "s", project: "api") == ["session_id": "s", "hook_event_name": "Notification",
            "message": "Claude needs your permission to use Bash", "notification_type": "permission_prompt", "cwd": "/api"])
        #expect(CLI.sample("nonsense", session: "s", project: nil) == nil)
    }

    // MARK: demo

    @Test func theDemoTellsItsStory() throws {
        let fixture = try HookTestServer()
        #expect(run("demo", socket: fixture.socket) == 0)
        #expect(output.slept == CLI.story.map(\.hold).filter { $0 > 0 })
        #expect(output.slept.reduce(0, +) < 45, "a short story")
        #expect(output.printed.components(separatedBy: "\n").count == CLI.story.count)
        #expect(output.printed.hasPrefix("demo-api: UserPromptSubmit\ndemo-api: PreToolUse Read\ndemo-web: UserPromptSubmit\n"))

        #expect(fixture.wait(for: CLI.story.count))
        let events = fixture.events
        #expect(events.count == CLI.story.count)                    // every step shows, none is swallowed
        for event in events where event.session != nil {
            #expect(event.project == (event.session == "demo-api" ? "api" : "web"))
            #expect(event.app == "com.apple.Terminal")
        }
        #expect(events.first == IslandEvent(session: "demo-api", mood: .listening, text: "on it", agent: "Claude Code", project: "api",
                                            title: "add rate limiting to the login endpoint", app: "com.apple.Terminal", newTurn: true))
        #expect(events.contains { $0.badge == .set(Badge(kind: .tests, text: "Tests failed")) })
        #expect(events.contains { $0.badge == .clearFailures })
        #expect(events.contains { $0.mood == .needsYou && $0.text == "needs your OK: running npm install sticky-header" })
        #expect(events.contains { $0.badge == .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/demo/api/pull/42")) })
        #expect(events.filter { $0.mood == .done }.map(\.session) == ["demo-api", "demo-web"])
        #expect(events.contains { $0.mood == .dance && $0.session == nil })
        #expect(events.suffix(2).map(\.sessionEnded) == [true, true])
        #expect(!events.contains { $0.keepsWaiting })
    }
}
