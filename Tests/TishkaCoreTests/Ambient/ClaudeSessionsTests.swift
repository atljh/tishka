import Foundation
import Testing
@testable import TishkaCore

/// `claude agents --json`, read.
@Suite struct ClaudeSessionListTests {
    private func read(_ text: String) -> [ClaudeSession]? { ClaudeSession.list(Data(text.utf8)) }

    @Test func aBackgroundSessionAndATerminal() {
        let list = read("""
        [{"pid":11,"cwd":"/Users/me/api","kind":"background","startedAt":1798117122960,"sessionId":"aaaa-1","name":"fix the login","status":"busy","id":"1f2e3d4c","state":"working"},
         {"pid":12,"cwd":"/Users/me","kind":"interactive","startedAt":1798117122960,"sessionId":"bbbb-2","status":"waiting","waitingFor":"permission prompt"}]
        """)
        #expect(list == [ClaudeSession(id: "aaaa-1", job: "1f2e3d4c", name: "fix the login", cwd: "/Users/me/api", pid: 11, phase: .working),
                         ClaudeSession(id: "bbbb-2", cwd: "/Users/me", pid: 12, phase: .waiting, question: "needs your OK")])
    }

    /// Seen for real: answering again, and still marked as blocked from before.
    @Test func whatItDoesNowGoesFirst() {
        #expect(ClaudeSession.phase(status: "busy", state: "blocked") == .working)
        #expect(ClaudeSession.phase(status: "waiting", state: "working") == .waiting)
        #expect(ClaudeSession.phase(status: "idle", state: "blocked") == .waiting)
        #expect(ClaudeSession.phase(status: "idle", state: "working") == .working, "between two steps of its own")
        #expect(ClaudeSession.phase(status: nil, state: "blocked") == .waiting, "its process is gone, its question is not")
        #expect(ClaudeSession.phase(status: "idle", state: "done") == .done)
        #expect(ClaudeSession.phase(status: "idle", state: nil) == .idle)
        #expect(ClaudeSession.phase(status: "pondering", state: "adrift") == .idle, "words of a later version")
    }

    @Test func whatMakesNoSenseIsPassedOver() {
        #expect(read("") == nil && read("error: unknown option '--json'") == nil && read("{}") == nil)
        #expect(read("[]") == [])
        let list = read(#"[1, null, {"sessionId":"x"}, {"cwd":"/a"}, {"sessionId":"hands","cwd":"/a"}, {"sessionId":7,"cwd":"/a"}, {"sessionId":"ok","cwd":"/a","pid":99999999999,"name":5,"mood":{"new":true}}]"#)
        #expect(list == [ClaudeSession(id: "ok", cwd: "/a", phase: .idle)])
    }

    /// The short id ends up in a command line.
    @Test func aShortIdIsJustThat() {
        for bad in ["", "a b", "a;b", "$(x)", "'", "--all", "-x", "a/b", "é", String(repeating: "a", count: 65)] { #expect(!ClaudeSession.isJob(bad), "\(bad)") }
        for good in ["1f2e3d4c", "Ab-9"] { #expect(ClaudeSession.isJob(good)) }
        #expect(read(#"[{"sessionId":"s","cwd":"/a","id":"x; rm -rf ~","state":"done"}]"#)?.first?.job == nil)
    }

    @Test func aNameIsShortMaskedAndNotItsId() {
        func name(_ name: String) -> String? { read(#"[{"sessionId":"s","cwd":"/a","id":"1f2e3d4c","name":"\#(name)"}]"#)?.first?.name }
        #expect(name("1f2e3d4c") == nil && name("  ") == nil)
        #expect(name("fix\\nthe login") == "fix the login")
        #expect(name("use sk-ant-REDACTED")?.contains("abcdefghij") == false)
        #expect((name(String(repeating: "long ", count: 40))?.count ?? 0) <= 60)
    }
}

/// The list, beside the hooks.
@MainActor @Suite struct ClaudeSessionTrackerTests {
    private var tracker = ClaudeSessionTracker(home: "/Users/me")
    private func at(_ seconds: TimeInterval) -> Date { IslandRig.start.addingTimeInterval(seconds) }

    private func session(_ phase: ClaudeSession.Phase, name: String? = "fix the login", job: String? = "1f2e3d4c", id: String = "s", cwd: String = "/Users/me/api") -> ClaudeSession {
        ClaudeSession(id: id, job: job, name: name, cwd: cwd, pid: 11, phase: phase)
    }

    /// The rows of an island that has heard all that and is being looked at.
    private func tiles(_ rig: IslandRig, _ events: [IslandEvent]) -> [Tile] {
        events.forEach(rig.post)
        rig.handle(.hover(true))
        rig.pass(1)
        return rig.snapshot.tiles
    }

    @Test mutating func whatWasOverBeforeIsOldNews() {
        let list = [session(.done, id: "a"), session(.idle, id: "b"), session(.failed, id: "c"), session(.stopped, id: "d"), session(.working, id: "e"), session(.waiting, id: "f")]
        #expect(Set(tiles(IslandRig(), tracker.ingest(list, at: at(0))).map(\.id)) == ["e", "f"])
        #expect(tracker.ingest(list, at: at(20)).isEmpty, "the same list says nothing new")
    }

    /// He was closed while it worked, and it finished meanwhile.
    @Test mutating func whatHeRemembersAtWorkMayBeOver() {
        let rig = IslandRig()
        #expect(tiles(rig, [IslandEvent(session: "s", mood: .working, project: "api")]).map(\.kind) == [.working])
        #expect(tiles(rig, tracker.ingest([session(.done)], at: at(0))).map(\.kind) == [.idle])
    }

    @Test mutating func aTurnWithoutHooks() throws {
        let tile = try #require(tiles(IslandRig(), tracker.ingest([session(.working)], at: at(0))).first)
        #expect(tile.title == "fix the login" && tile.subtitle == "api")
        let done = tracker.ingest([session(.done)], at: at(60))
        #expect(done.map(\.mood) == [.done])
        #expect(tracker.ingest([session(.idle)], at: at(80)).isEmpty, "at rest is at rest")
        #expect(tracker.ingest([session(.working)], at: at(100)).map(\.newTurn) == [true])
        #expect(tracker.ingest([session(.waiting)], at: at(120)).map(\.mood) == [.needsYou])
        #expect(tracker.ingest([session(.working)], at: at(140)).map(\.newTurn) == [false], "the same turn, answered")
        #expect(tracker.ingest([session(.failed)], at: at(160)).map(\.turnEnded) == [true])
    }

    /// The hook spoke while the list was on its way: the list shows what was.
    @Test mutating func aHookOutranksAListThatIsLate() {
        _ = tracker.ingest([session(.working)], at: at(0))
        _ = tracker.heard(IslandEvent(session: "s", mood: .needsYou, text: "needs your OK: running tests"), at: at(10))
        #expect(tracker.ingest([session(.working)], at: at(9)).isEmpty)
        #expect(tracker.ingest([session(.working)], at: at(12)).isEmpty, "not settled yet")
        #expect(tracker.ingest([session(.waiting)], at: at(20)).isEmpty, "they agree, and the hook said it better")
        #expect(tracker.ingest([session(.working)], at: at(30)).map(\.mood) == [.working], "answered, and no hook came")
    }

    @Test mutating func whatHooksCannotTell() {
        _ = tracker.heard(IslandEvent(session: "s", mood: .done, text: "done"), at: at(0))
        let waits = tracker.ingest([session(.waiting)], at: at(10))
        #expect(waits.map(\.mood) == [.needsYou] && waits[0].text == nil, "it stopped to ask")
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(20))
        let broken = tracker.ingest([session(.idle)], at: at(30))
        #expect(broken.map(\.interrupted) == [true] && broken[0].mood == nil, "an Esc that no hook told of")
    }

    @Test mutating func aNameArrivesAndAnswersNothing() {
        let rig = IslandRig()
        let asks = tracker.heard(IslandEvent(session: "s", mood: .needsYou, text: "needs your OK: running tests", project: "api", title: "please could you"), at: at(0))
        #expect(tiles(rig, [asks]).map(\.title) == ["please could you"])
        let named = tiles(rig, tracker.ingest([session(.waiting)], at: at(1)))
        #expect(named.map(\.title) == ["fix the login"] && named.map(\.kind) == [.waiting], "named, and still waiting")
        #expect(tiles(rig, tracker.ingest([session(.waiting, name: "the login, again")], at: at(20))).map(\.title) == ["the login, again"])
        #expect(tracker.heard(IslandEvent(session: "s", mood: .working), at: at(30)).name == "the login, again", "hooks carry it from here on")
    }

    /// Several sessions in one folder: only their names tell them apart.
    @Test mutating func theyAreCalledByTheirNames() {
        let rig = IslandRig()
        tracker.ingest([session(.waiting), session(.working, name: nil, id: "t", cwd: "/Users/me/web")], at: at(0)).forEach(rig.post)
        #expect(rig.snapshot.question?.title == "fix the login · api" && rig.snapshot.question?.text == "Waiting for you")
        rig.pass(20)   // the card has folded
        #expect(rig.snapshot.line?.text == "Needs you · fix the login")
        #expect(Set(tiles(rig, []).map(\.title)) == ["fix the login", "Claude Code"])
    }

    @Test mutating func goneFromTheList() {
        _ = tracker.ingest([session(.working, id: "a"), session(.idle, id: "b"), session(.working, id: "c")], at: at(0))
        _ = tracker.heard(IslandEvent(session: "c", mood: .working), at: at(5))
        _ = tracker.heard(IslandEvent(session: "new", mood: .working), at: at(5))
        let gone = tracker.ingest([], at: at(20))
        #expect(gone.map(\.session) == ["a", "a", "b", "c"], "one that is not listed yet stays")
        #expect(gone.map(\.mood) == [.done, nil, nil, nil] && gone.map(\.sessionEnded) == [false, true, true, true])
        #expect(tracker.ingest([], at: at(40)).isEmpty)
    }

    @Test mutating func stoppedByTheUser() {
        _ = tracker.ingest([session(.working)], at: at(0))
        #expect(tracker.ingest([session(.stopped)], at: at(20)).map(\.sessionEnded) == [true])
        #expect(tracker.ingest([session(.stopped)], at: at(40)).isEmpty)
    }

    @Test mutating func aLongTurnIsStillATurn() {
        _ = tracker.ingest([session(.working)], at: at(0))
        #expect(tracker.ingest([session(.working)], at: at(170)).isEmpty)
        let still = tracker.ingest([session(.working)], at: at(190))
        #expect(still.map(\.mood) == [.working] && !still[0].newTurn)
        #expect(tracker.ingest([session(.working)], at: at(200)).isEmpty)
    }

    @Test mutating func aTerminalIsLookedUpOnce() {
        var asked = 0
        let terminal = session(.working, job: nil)
        #expect(tracker.ingest([terminal], at: at(0)) { asked += 1; return $0 == 11 ? "com.example.term" : nil }.map(\.app) == ["com.example.term"])
        #expect(tracker.ingest([session(.done, job: nil)], at: at(20)) { _ in asked += 1; return nil }.map(\.app) == ["com.example.term"])
        _ = tracker.ingest([session(.working, id: "background")], at: at(40)) { _ in asked += 1; return nil }
        #expect(asked == 1, "a background session has no window to look for")
    }

    @Test mutating func switchedOff() {
        _ = tracker.ingest([session(.working, id: "a"), session(.done, id: "b")], at: at(0))
        _ = tracker.heard(IslandEvent(session: "c", mood: .working), at: at(1))
        #expect(tracker.endAll().map(\.session) == ["a", "b"])
        #expect(tracker.ingest([session(.done, id: "b")], at: at(20)).map(\.mood) == [.idle], "from the beginning")
    }

    @Test func theFolderOfAWorktree() {
        func project(_ cwd: String) -> String { AgentTracker.project(cwd, home: "/Users/me") }
        #expect(project("/Users/me/code/shop/.claude/worktrees/v0.1") == "shop")
        #expect(project("/Users/me/code/shop/.claude/worktrees/v0.1/web/") == "shop")
        #expect(project("/Users/me/") == "~" && project("/Users/me/code/shop") == "shop")
        #expect(project("/Users/me/.claude/worktrees/x") == "~")
    }

    @Test mutating func aFloodOfHooksIsForgotten() {
        for n in 0..<1_000 { _ = tracker.heard(IslandEvent(session: "s\(n)", mood: .working), at: at(Double(n))) }
        #expect(tracker.remembered == ClaudeSessionTracker.cap)
    }
}
