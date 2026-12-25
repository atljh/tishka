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

    /// Seen for real: "busy" and "blocked". Claude Code 2.1.358 prints that of a session that waits for the user beside a command left running.
    @Test func whereItsWorkStandsGoesBeforeBusy() {
        func reads(_ status: String?, _ state: String?, _ phase: ClaudeSession.Phase, live: Bool) -> Bool {
            ClaudeSession.phase(status: status, state: state) == (phase, live)
        }
        #expect(reads("busy", "working", .working, live: true) && reads("busy", nil, .working, live: true) && reads("busy", "adrift", .working, live: true))
        #expect(reads("busy", "blocked", .waiting, live: false) && reads("busy", "failed", .failed, live: false) && reads("busy", "stopped", .stopped, live: false))
        #expect(reads("waiting", "working", .waiting, live: true))
        #expect(reads("idle", "blocked", .waiting, live: false))
        #expect(reads("idle", "working", .working, live: false), "between two steps of its own")
        #expect(reads(nil, "blocked", .waiting, live: false), "its process is gone, its question is not")
        #expect(reads(nil, "working", .died, live: false), "its process is gone: nobody is at work")
        #expect(reads("idle", "done", .done, live: false))
        #expect(reads("busy", "done", .done, live: false), "its turn is over: what is busy is a command it left in the background")
        #expect(reads("idle", nil, .idle, live: true))
        #expect(reads("pondering", "adrift", .unknown, live: false), "words of a later version")
    }

    /// The same conversation resumed in a second terminal: two entries with one id, and the order they come in may change.
    @Test func oneConversationInTwoTerminalsIsOneSession() {
        let rests = #"{"pid":11,"cwd":"/a","sessionId":"s","status":"idle"}"#, asks = #"{"pid":12,"cwd":"/a","sessionId":"s","status":"waiting","waitingFor":"input needed"}"#
        let works = #"{"pid":13,"cwd":"/a","sessionId":"s","status":"busy"}"#, gone = #"{"cwd":"/a","sessionId":"s","id":"1f2e3d4c","state":"done"}"#
        #expect(read("[\(rests),\(asks),\(works)]")?.map(\.pid) == [12] && read("[\(works),\(asks),\(rests)]")?.map(\.pid) == [12])
        #expect(read("[\(rests),\(works)]")?.map(\.pid) == [13] && read("[\(gone),\(rests)]")?.map(\.pid) == [11])
    }

    /// `/model` or `/resume` in a terminal: whoever opened it is sitting there.
    @Test func aMenuOfHisOwnIsNoQuestion() {
        let menu = #""cwd":"/a","sessionId":"s","status":"waiting","waitingFor":"dialog open""#
        #expect(read("[{\(menu)}]")?.first?.phase == .unknown)
        #expect(read(#"[{\#(menu),"id":"1f2e3d4c","state":"blocked"}]"#)?.first?.phase == .waiting, "in the background nobody sees it")
    }

    @Test func whatMakesNoSenseIsPassedOver() {
        #expect(read("") == nil && read("error: unknown option '--json'") == nil && read("{}") == nil)
        #expect(read("[]") == [])
        let list = read(#"[1, null, {"sessionId":"x"}, {"cwd":"/a"}, {"sessionId":"hands","cwd":"/a"}, {"sessionId":7,"cwd":"/a"}, {"sessionId":"ok","cwd":"/a","pid":99999999999,"name":5,"mood":{"new":true}}]"#)
        #expect(list == [ClaudeSession(id: "ok", cwd: "/a", phase: .unknown, live: false)])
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

    /// Claude Code calls a session in a terminal "api-3f" until it has a name. What it was asked first says more.
    @Test func aNameMadeUpFromTheFolderIsNone() {
        func name(_ name: String, _ more: String = "") -> String? { read(#"[{"sessionId":"s","cwd":"/Users/me/my-app","name":"\#(name)"\#(more)}]"#)?.first?.name }
        #expect(name("my-app-3f") == nil)
        #expect(name("my-app-v2") == "my-app-v2" && name("my-app-3f7") == "my-app-3f7" && name("other-3f") == "other-3f", "somebody chose these")
        #expect(name("my-app-3f", #","id":"1f2e3d4c""#) == "my-app-3f", "those in the background get no such names")
    }

    /// Of the folder's name it keeps four words and 40 characters, small letters and digits, and makes the rest a "-".
    @Test func aNameMadeUpFromAnyFolderIsNone() {
        func name(_ name: String, in folder: String) -> String? { read(#"[{"sessionId":"s","cwd":"/Users/me/\#(folder)","name":"\#(name)"}]"#)?.first?.name }
        for (folder, slug) in [("MyApp", "myapp"), ("my_app", "my-app"), (".dotfiles", "dotfiles"), ("site (old) v2.1 for me", "site-old-v2-1-for"), ("Проект", "claude"),
                               ("a-name-that-is-cut-just-behind-a-hyphen-now", "a-name-that-is-cut-just-behind-a-hyphen")] {
            #expect(name("\(slug)-3f", in: folder) == nil, "\(folder)")
        }
        #expect(name("api-db", in: "api-server") == "api-db" && name("claude-3f", in: "api") == "claude-3f", "somebody chose these")
        for (made, now) in [("shop-3f", "shop/.claude/worktrees/v0.1"), ("v0-1-3f", "shop/.claude/worktrees/v0.1")] { #expect(name(made, in: now) == nil, "\(made)") }
    }
}

/// The list, beside the hooks.
@MainActor @Suite struct ClaudeSessionTrackerTests {
    private var tracker = ClaudeSessionTracker(home: "/Users/me")
    private func at(_ seconds: TimeInterval) -> Date { IslandRig.start.addingTimeInterval(seconds) }

    /// - Parameter live: whether its process says so itself. As the command has it, unless given: how a turn ended is only ever a mark.
    private func session(_ phase: ClaudeSession.Phase, live: Bool? = nil, name: String? = "fix the login", job: String? = "1f2e3d4c", id: String = "s",
                         cwd: String = "/Users/me/api") -> ClaudeSession {
        ClaudeSession(id: id, job: job, name: name, cwd: cwd, pid: 11, phase: phase, live: live ?? [.working, .waiting, .idle].contains(phase))
    }

    /// The rows of an island that has heard all that and is being looked at, with that of a question whose card is open.
    private func tiles(_ rig: IslandRig, _ events: [IslandEvent]) -> [Tile] {
        events.forEach(rig.post)
        rig.handle(.hover(true))
        rig.pass(1)
        return rig.island.sessions.tiles
    }

    @Test mutating func whatWasOverBeforeIsOldNews() {
        let list = [session(.done, id: "a"), session(.idle, id: "b"), session(.failed, id: "c"), session(.stopped, id: "d"), session(.working, id: "e"), session(.waiting, id: "f")]
        #expect(Set(tiles(IslandRig(), tracker.ingest(list, at: at(0))).map(\.id)) == ["e", "f"])
        #expect(tracker.ingest(list, at: at(20)).isEmpty, "the same list says nothing new")
    }

    /// He was closed while it worked, and it finished meanwhile, or the Mac was restarted.
    @Test func whatHeRemembersAtWorkMayBeOver() {
        for phase in [ClaudeSession.Phase.done, .died] {
            let rig = IslandRig()
            var tracker = ClaudeSessionTracker(home: "/Users/me")
            #expect(tiles(rig, [IslandEvent(session: "s", mood: .working, project: "api")]).map(\.kind) == [.working])
            #expect(tiles(rig, tracker.ingest([session(phase)], at: at(0))).map(\.kind) == [.idle], "\(phase)")
        }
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
        #expect(tracker.ingest([session(.failed)], at: at(160)).isEmpty && tracker.unsure, "a mark may be old: once more")
        #expect(tracker.ingest([session(.failed)], at: at(165)).map(\.turnEnded) == [true] && !tracker.unsure)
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
        #expect(tracker.ingest([session(.waiting)], at: at(5)).allSatisfy { $0.mood == nil } && tracker.unsure, "a hook may be about to say it better")
        let waits = tracker.ingest([session(.waiting)], at: at(10))
        #expect(waits.map(\.mood) == [.needsYou] && waits[0].text == nil, "it stopped to ask")
        let left = tracker.ingest([session(.idle)], at: at(20))
        #expect(left.map(\.interrupted) == [true] && left[0].mood == nil, "an Esc that no hook told of")
    }

    /// The turn is over and its helpers go on: the session itself looks idle then, and only their hooks tell.
    @Test mutating func whileHooksSpeakOfWorkThereIsSome() {
        for second in stride(from: 0.0, through: 600, by: 100) {
            _ = tracker.heard(IslandEvent(session: "s", mood: .working, text: "reading"), at: at(second))
            #expect(tracker.ingest([session(.idle, name: nil, job: nil)], at: at(second + 50)).isEmpty && !tracker.unsure)
        }
        #expect(tracker.ingest([session(.idle, name: nil, job: nil)], at: at(790)).map(\.interrupted) == [true], "helpers and all, broken off")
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

    /// A terminal that was closed, or one that moved to the background under another id: no word of how it ended, so no chime.
    @Test mutating func goneFromTheList() {
        _ = tracker.ingest([session(.working, id: "a"), session(.idle, id: "b"), session(.working, id: "c")], at: at(0))
        _ = tracker.heard(IslandEvent(session: "c", mood: .working), at: at(5))
        _ = tracker.heard(IslandEvent(session: "new", mood: .working), at: at(5))
        #expect(tracker.ingest([], at: at(7)).isEmpty && tracker.ingest([], at: at(10)).map(\.session) == ["a", "b"], "c spoke after the first of these")
        #expect(tracker.ingest([], at: at(13)) == [IslandEvent(session: "c", interrupted: true, sessionEnded: true)], "one that no list had yet stays")
        #expect(tracker.ingest([], at: at(40)).isEmpty && !tracker.unsure)
    }

    /// Whoever closes its terminal, or removes it from the list, has seen what it had to show.
    @Test mutating func whatTheUserHasClosedLeavesNoTile() {
        let rig = IslandRig()
        #expect(tiles(rig, tracker.ingest([session(.working)], at: at(0))).map(\.kind) == [.working])
        #expect(tiles(rig, tracker.ingest([session(.done)], at: at(20))).map(\.kind) == [.done])
        #expect(tiles(rig, tracker.ingest([], at: at(40))).map(\.kind) == [.done])
        #expect(tiles(rig, tracker.ingest([], at: at(45))).isEmpty)
    }

    /// The same when a hook tells of it, as it does when the window is closed. A `claude -p` run ends with its turn, and nobody may have looked.
    @Test func aWindowThatIsClosedTakesItsTileAlong() {
        for (end, kinds) in [(600.0, []), (5, [Tile.Kind.done])] {
            let rig = IslandRig()
            var tracker = ClaudeSessionTracker(home: "/Users/me")
            let events = [(0.0, IslandEvent(session: "s", mood: .done, project: "api")), (end, IslandEvent(session: "s", sessionEnded: true))]
            #expect(tiles(rig, events.map { tracker.heard($1, at: at($0)) }).map(\.kind) == kinds, "\(end) s after its turn")
        }
    }

    /// Claude Code may be replacing itself just then.
    @Test mutating func oneShortListEndsNothing() {
        _ = tracker.ingest([session(.working)], at: at(0))
        #expect(tracker.ingest([], at: at(15)).isEmpty && tracker.unsure)
        #expect(tracker.ingest([session(.working)], at: at(20)).isEmpty && !tracker.unsure)
        #expect(tracker.ingest([], at: at(35)).isEmpty, "and it takes two in a row")
    }

    @Test mutating func stoppedByTheUser() {
        _ = tracker.ingest([session(.working)], at: at(0))
        #expect(tracker.ingest([session(.stopped)], at: at(20)).isEmpty)
        #expect(tracker.ingest([session(.stopped)], at: at(25)).map(\.sessionEnded) == [true])
        #expect(tracker.ingest([session(.stopped)], at: at(40)).isEmpty)
    }

    // MARK: What came in the wrong order

    /// The hook said "done", with its chime. Whatever is still busy after that tidies up, and the mark comes late.
    @Test mutating func aTurnThatIsOverIsNotBegunAgainByALateList() {
        let rig = IslandRig()
        _ = tiles(rig, tracker.ingest([session(.working)], at: at(0)))
        #expect(tiles(rig, [tracker.heard(IslandEvent(session: "s", mood: .done), at: at(10))]).map(\.kind) == [.done])
        for (second, late) in [(14.0, session(.working)), (20, session(.working, live: false)), (100, session(.working)), (3_000, session(.working, live: false))] {
            #expect(tracker.ingest([late], at: at(second)).isEmpty, "\(second)")
        }
        #expect(tracker.ingest([session(.done)], at: at(3_010)).isEmpty)
    }

    /// "Start the dev server": its hooks said that the turn is over, and the server keeps the session busy for as long as it runs. Or it is
    /// compacted, an hour after its turn, which no hook tells of. Neither is a turn, with a chime at its end.
    @Test mutating func whatGoesOnAfterATurnIsNotANewOne() {
        _ = tracker.heard(IslandEvent(session: "s", mood: .done), at: at(0))
        #expect([20.0, 300, 3_000].allSatisfy { tracker.ingest([session(.working, name: nil)], at: at($0)).isEmpty }, "a command left in the background")
        _ = tracker.ingest([session(.idle, name: nil)], at: at(3_600))
        #expect([3_620.0, 3_700].allSatisfy { tracker.ingest([session(.working, name: nil)], at: at($0)).isEmpty }, "compacted")
        for told in [IslandEvent(session: "t", mood: .working), IslandEvent(session: "t", interrupted: true)] { _ = tracker.heard(told, at: at(4_000)) }
        #expect(tracker.ingest([session(.working, name: nil, id: "t")], at: at(4_200)).isEmpty, "an Esc stops no server either; helpers that go on have hooks")
    }

    /// `/goal`, or a Stop hook of the user's, has sent Claude back to work once, and may do so again. One chime at the end, not one for each round.
    @Test mutating func sentBackToWorkOnceTheListTellsOfTheEnd() {
        var again = IslandEvent(session: "s", mood: .done, text: "done")
        again.mayGoOn = true
        #expect(tracker.heard(again, at: at(0)).mood == .done, "no list has it, so nobody else would tell")
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(1))
        _ = tracker.ingest([session(.working)], at: at(10))
        #expect(tracker.heard(again, at: at(20)).mood == .working)
        #expect(tracker.ingest([session(.working)], at: at(21)).isEmpty, "sent back")
        #expect(tracker.ingest([session(.idle)], at: at(22)).map(\.mood) == [.done], "that was the last one")
        _ = tracker.ingest([session(.waiting)], at: at(30))
        #expect(tracker.heard(again, at: at(40)).mood == .working, "whatever it asked is answered")
        #expect(tracker.ingest([session(.idle)], at: at(41)).map(\.mood) == [.done])
        #expect(tracker.ingest([session(.working)], at: at(3_600)).isEmpty, "compacted: the turn was over all the same")
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(4_000))
        _ = tracker.ingest([session(.working, job: nil)], at: at(4_005))
        _ = tracker.heard(again, at: at(4_010))
        #expect(tracker.heard(IslandEvent(session: "s", sessionEnded: true), at: at(4_011)).mood == .done, "a claude -p run: no list will tell")
    }

    /// His hooks were taken out of Claude Code while it ran.
    @Test mutating func whereHooksHaveFallenSilentTheListSpeaks() {
        _ = tracker.heard(IslandEvent(session: "s", mood: .done), at: at(0))
        _ = tracker.ingest([session(.done)], at: at(5))
        #expect(tracker.ingest([session(.working)], at: at(200)).isEmpty && tracker.ingest([session(.done)], at: at(260)).isEmpty, "once it may have been a compaction")
        #expect(tracker.ingest([session(.working)], at: at(280)).map(\.newTurn) == [true])
        #expect(tracker.ingest([session(.done)], at: at(300)).map(\.mood) == [.done], "and tells how it ended")
    }

    /// It looked idle, and that was wrong.
    @Test mutating func aGuessOfHisOwnIsTakenBackAtOnce() {
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(0))
        #expect(tracker.ingest([session(.idle)], at: at(200)).map(\.interrupted) == [true])
        #expect(tracker.ingest([session(.working)], at: at(205)).map(\.mood) == [.working])
    }

    /// A helper works on beside the question, without a pause. The question is answered, and no hook says so.
    @Test mutating func aQuestionBesideWorkingHelpersIsCleared() {
        let rig = IslandRig()
        let asks = tracker.heard(IslandEvent(session: "s", mood: .needsYou, text: "needs your OK: running tests", project: "api"), at: at(0))
        let helper = tracker.heard(IslandEvent(session: "s", mood: .working, text: "reading", keepsWaiting: true), at: at(19))
        #expect(tiles(rig, [asks, helper]).map(\.kind) == [.waiting])
        #expect(tiles(rig, tracker.ingest([session(.working)], at: at(20))).map(\.kind) == [.working])
    }

    /// It asked before he came, or something no hook tells of. A helper that works on beside it is not the answer: the list tells of that.
    @Test mutating func aQuestionThatOnlyTheListKnowsOf() {
        let rig = IslandRig(), helper = IslandEvent(session: "s", mood: .working, text: "reading", project: "api")
        #expect(tiles(rig, tracker.ingest([session(.waiting)], at: at(0))).map(\.kind) == [.waiting])
        #expect(tiles(rig, [tracker.heard(helper, at: at(10)), tracker.heard(IslandEvent(session: "s", mood: .needsYou), at: at(11)), tracker.heard(helper, at: at(12))]).map(\.kind) == [.waiting])
        #expect(tiles(rig, tracker.ingest([session(.working)], at: at(13))).map(\.kind) == [.working], "answered")
        _ = tiles(rig, tracker.ingest([session(.waiting)], at: at(20)) + tracker.ingest([session(.waiting)], at: at(25)))
        #expect(tiles(rig, [tracker.heard(IslandEvent(session: "s", mood: .listening, newTurn: true), at: at(26))]).map(\.kind) == [.working], "nobody types a prompt while it asks")
    }

    /// Asked, answered, and answered again in a moment: the mark of the question before still stands.
    @Test mutating func aMarkFromTheTurnBeforeIsNoQuestion() {
        _ = tracker.ingest([session(.waiting, live: false)], at: at(0))
        _ = tracker.ingest([session(.working)], at: at(10))
        #expect(tracker.ingest([session(.waiting, live: false)], at: at(15)).isEmpty)
        #expect(tracker.ingest([session(.done)], at: at(20)).map(\.mood) == [.done])
        #expect(tracker.ingest([session(.waiting, live: false)], at: at(40)).isEmpty && tracker.ingest([session(.waiting, live: false)], at: at(43)).isEmpty)
        #expect(tracker.ingest([session(.waiting, live: false)], at: at(46)).map(\.mood) == [.needsYou], "but it stands now")
        #expect(tracker.ingest([session(.working)], at: at(60)).map(\.mood) == [.working])
        #expect(tracker.ingest([session(.waiting)], at: at(70)).map(\.mood) == [.needsYou], "and a prompt on its screen is believed at once")
    }

    /// Its hooks told of "done" already: "stopped" for the same turn would be the second chime.
    @Test mutating func aTurnIsAnnouncedOnce() {
        _ = tracker.heard(IslandEvent(session: "s", mood: .done), at: at(0))
        for second in [5.0, 10, 15, 300] {
            #expect(tracker.ingest([session(.failed)], at: at(second)).allSatisfy { $0.mood == nil } && !tracker.unsure, "\(second)")
        }
    }

    /// It was at rest when he first saw it. What happens after that is news.
    @Test mutating func whatWasAtRestMayStillFail() {
        _ = tracker.ingest([session(.idle, id: "a"), session(.done, id: "b")], at: at(0))
        _ = tracker.ingest([session(.failed, id: "a"), session(.stopped, id: "b")], at: at(60))
        let news = tracker.ingest([session(.failed, id: "a"), session(.stopped, id: "b")], at: at(65))
        #expect(news.map(\.turnEnded) == [true, false] && news.map(\.sessionEnded) == [false, true])
    }

    /// The list was asked for while the session was still there.
    @Test mutating func aLateListBringsNobodyBack() {
        let terminal = session(.working, job: nil)
        _ = tracker.ingest([terminal], at: at(0))
        #expect(tracker.heard(IslandEvent(session: "s", sessionEnded: true), at: at(10)).sessionEnded)
        #expect(tracker.ingest([terminal], at: at(9)).isEmpty && tracker.ingest([terminal], at: at(12)).isEmpty)
        #expect(tracker.ingest([], at: at(14)).isEmpty && tracker.remembered == 0, "told already")
        _ = tracker.heard(IslandEvent(session: "s", sessionEnded: true), at: at(20))
        #expect(tracker.heard(IslandEvent(session: "s"), at: at(21)) == IslandEvent(session: "s"), "a stray hook")
        #expect(tracker.ingest([terminal], at: at(30)).map(\.newTurn) == [true], "resumed")
    }

    /// Claude Code stops the process of a session in the background that has been at rest for an hour. Its question stands, and is not a new one.
    @Test mutating func oneInTheBackgroundOutlivesItsProcess() {
        let rig = IslandRig()
        #expect(tiles(rig, tracker.ingest([session(.waiting)], at: at(0))).map(\.kind) == [.waiting])
        rig.take()
        #expect(tiles(rig, [tracker.heard(IslandEvent(session: "s", project: "api", sessionEnded: true), at: at(3_600))]).map(\.kind) == [.waiting])
        #expect(tracker.ingest([session(.waiting, live: false)], at: at(3_610)).isEmpty && !rig.take().contains(.chime(.needsYou)))
        _ = tracker.ingest([], at: at(3_700))
        #expect(tiles(rig, tracker.ingest([], at: at(3_705))).isEmpty, "deleted")
    }

    /// Its process died, and it is still marked as working. Said again and again, that would keep the Mac awake for good.
    @Test mutating func withoutAProcessNobodyWorks() {
        let rig = IslandRig()
        #expect(tiles(rig, tracker.ingest([session(.working), session(.died, id: "old")], at: at(0))).map(\.id) == ["s"])
        #expect(tiles(rig, tracker.ingest([session(.died)], at: at(15))).map(\.kind) == [.working] && tracker.unsure, "it may only be starting again")
        rig.take()
        #expect(tiles(rig, tracker.ingest([session(.died)], at: at(20))).map(\.kind) == [.idle] && !rig.take().contains { if case .chime = $0 { true } else { false } })
        #expect(tracker.ingest([session(.working)], at: at(60)).map(\.newTurn) == [true], "and there it is again")
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(70))
        #expect([90.0, 100, 240].allSatisfy { tracker.ingest([session(.died)], at: at($0)).isEmpty }, "its hooks say that it works")
        #expect([260.0, 265].flatMap { tracker.ingest([session(.died)], at: at($0)) }.map(\.interrupted) == [true], "until they fall silent")
        #expect([280.0, 285, 290].flatMap { tracker.ingest([session(.failed)], at: at($0)) }.map(\.mood) == [.failed], "he was there, so that is news")
    }

    /// "Working · 3h" is still three hours after he was closed and opened again.
    @Test mutating func whatHeRemembersAtWorkGoesOn() {
        let rig = IslandRig()
        #expect(tiles(rig, [IslandEvent(session: "s", mood: .working, project: "api")]).map(\.status) == ["Working"])
        rig.pass(600)
        #expect(tiles(rig, tracker.ingest([session(.working)], at: at(600))).map(\.status) == ["Working · 10m"])
    }

    /// With a menu open, `/model` say, there is no telling. Then it is closed, and nothing goes on.
    @Test mutating func firstSeenWithAMenuOpen() {
        let rig = IslandRig(), menu = session(.unknown, live: false, job: nil), word = IslandEvent(session: "s", project: "api")
        var lookedUp = 0
        #expect(tiles(rig, [IslandEvent(session: "s", mood: .working, project: "api")]).map(\.kind) == [.working], "he remembers it at work")
        for second in [0.0, 15] { _ = tiles(rig, tracker.ingest([menu], at: at(second)) { _ in lookedUp += 1; return nil }) }
        #expect(lookedUp == 1 && tracker.heard(word, at: at(16)) == word)
        #expect(tiles(rig, tracker.ingest([session(.idle, job: nil)], at: at(30))).map(\.kind) == [.idle])
    }

    /// The Mac was restarted: its process is gone, and the mark is brought up to date a while after he has looked.
    @Test func whatEndedBeforeHeCameIsNotAnnounced() {
        for mark in [ClaudeSession.Phase.failed, .stopped, .done] {
            var tracker = ClaudeSessionTracker(home: "/Users/me")
            #expect(tracker.ingest([session(.died)], at: at(0)).map(\.mood) == [.idle])
            let news = [5.0, 10, 15].flatMap { tracker.ingest([session(mark)], at: at($0)) }
            #expect(news.map(\.sessionEnded) == (mark == .stopped ? [true] : []), "\(mark)")
        }
    }

    /// Its terminal was closed while he was. The island remembers it at work, and nobody but the list can tell.
    @Test func whoeverLeftWhileHeWasClosed() {
        let file = stateFile(atWork: ["left": HookMapper.agent, "stayed": HookMapper.agent, "elsewhere": HookMapper.agent, "agent:codex": "Codex"])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rig = IslandRig(stateFile: file, after: 60)
        var tracker = ClaudeSessionTracker(home: "/Users/me", tiles: file)
        rig.post(tracker.heard(IslandEvent(session: "elsewhere", mood: .working), at: at(60)))   // of another folder than ~/.claude: no list has it
        #expect(tiles(rig, tracker.ingest([session(.working, id: "stayed")], at: at(65))).count == 4 && tracker.unsure)
        for second in [70.0, 75, 80] { _ = tiles(rig, tracker.ingest([session(.working, id: "stayed")], at: at(second))) }
        #expect(Set(tiles(rig, []).map(\.id)) == ["stayed", "elsewhere", "agent:codex"])
    }

    /// Whether the list still has it or not: what finished while he was closed still waits for the user.
    @Test func whatFinishedUnseenIsStillThereToSee() {
        let file = stateFile(atWork: ["left": HookMapper.agent, "listed": HookMapper.agent], done: ["left", "listed"])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rig = IslandRig(stateFile: file, after: 60)
        var tracker = ClaudeSessionTracker(home: "/Users/me", tiles: file)
        let news = [65.0, 70, 75].flatMap { tracker.ingest([session(.done, id: "listed")], at: at($0)) }
        #expect(news.filter(\.sessionEnded).map(\.session) == ["left"])
        #expect(tiles(rig, news).map(\.kind) == [.done, .done])
    }

    /// The first thing heard of a session may be the end of a tool call, which says nothing.
    @Test mutating func aBareWordIsNoBeginning() {
        #expect(tracker.heard(IslandEvent(session: "s", project: "api"), at: at(0)) == IslandEvent(session: "s", project: "api"))
        #expect(tracker.ingest([session(.working)], at: at(5)).map(\.mood) == [.working])
    }

    /// Claude goes about in folders, and a hook tells the one it is in. The tile stays with the project.
    @Test mutating func theProjectStaysTheSame() {
        let listed = session(.working, cwd: "/Users/me/shop/.claude/worktrees/v0.1")
        #expect(tracker.ingest([listed], at: at(0)).map(\.project) == ["shop"])
        #expect(tracker.heard(IslandEvent(session: "s", mood: .working, project: "Tests"), at: at(5)).project == "shop")
    }

    // MARK: The rest

    /// By an hour, while its hooks have just spoken and a question has yet to stand.
    @Test mutating func theClockIsSetBack() {
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(0))
        #expect(tracker.ingest([session(.waiting)], at: at(10)).allSatisfy { $0.mood == nil } && tracker.unsure)
        #expect(tracker.ingest([session(.waiting)], at: at(-3_600)).isEmpty)
        #expect(tracker.ingest([session(.waiting)], at: at(-3_595)).map(\.mood) == [.needsYou])
        _ = tracker.heard(IslandEvent(session: "s", mood: .working), at: at(-3_590))
        #expect([-7_200.0, -7_195, -7_190].flatMap { tracker.ingest([], at: at($0)) }.map(\.sessionEnded) == [true], "and once more, and it is gone")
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
        _ = tracker.ingest([session(.idle)], at: at(0))
        for n in 0..<1_000 { _ = tracker.heard(IslandEvent(session: "s\(n)", mood: .working), at: at(Double(n))) }
        #expect(tracker.remembered == ClaudeSessionTracker.cap + 1)
        #expect(tracker.ingest([session(.working)], at: at(1_000)).map(\.newTurn) == [true], "not the ones in the list")
    }
}

/// When he looks. Time is a number here.
@Suite struct ClaudeRoundsTests {
    private var rounds = ClaudeRounds()
    private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    /// One look that begins now and takes a tenth of a second. Returns how long after its end the next one is due.
    private mutating func look(at second: TimeInterval, news: Bool = false, busy: Bool = false, unsure: Bool = false) -> TimeInterval {
        rounds.begins()
        return rounds.ends(news: news, busy: busy, unsure: unsure, at: at(second)).timeIntervalSince(at(second))
    }

    @Test mutating func afterABellOnceMoreAndThenTheSlowRound() {
        #expect(look(at: 0, news: true) == 60)
        #expect(rounds.rings(at: at(30)) == at(30), "at once")
        #expect(look(at: 30, news: true, busy: true) == 5, "what rang may reach the list a moment later")
        #expect(look(at: 35, busy: true) == 15)
        #expect(look(at: 50, busy: true) == 15)
        #expect(look(at: 65) == 60)
        #expect(look(at: 125, unsure: true) == 5, "a doubt is settled soon")
    }

    @Test mutating func aBellSoonAfterALookOrDuringOneWaits() {
        _ = look(at: 10)
        #expect(rounds.rings(at: at(11)) == at(13))
        rounds.begins()
        _ = rounds.rings(at: at(13.05))
        #expect(rounds.ends(news: true, busy: false, unsure: false, at: at(13.1)) == at(16.1))
        #expect(rounds.rings(at: at(-9_000)) <= at(-8_997), "the clock was set back")
    }

    /// How often he looks in an hour, when it rings every second and each look brings the same.
    private mutating func looksInAnHour(fails: Bool) -> Int {
        var due = at(0), looks = 0
        for second in 0..<3_600 {
            due = min(due, rounds.rings(at: at(Double(second))))
            guard due <= at(Double(second)) else { continue }
            looks += 1
            rounds.begins()
            due = fails ? rounds.fails(at: at(Double(second))) : rounds.ends(news: false, busy: true, unsure: false, at: at(Double(second)))
        }
        return looks
    }

    @Test mutating func aFolderThatNeverRestsCostsNoMoreThanTheRound() {
        #expect((230...245).contains(looksInAnHour(fails: false)))
        #expect(look(at: 3_600, news: true) == 5 && rounds.rings(at: at(3_601)) == at(3_603), "and with the first news he is quick again")
    }

    /// `claude` hangs, or is too old to know the command.
    @Test mutating func aCommandThatFailsIsAskedLessAndLess() {
        #expect((14...17).contains(looksInAnHour(fails: true)))
        rounds.begins()
        #expect(rounds.fails(at: at(3_600)) == at(3_900) && rounds.rings(at: at(3_601)) == at(3_900))
        #expect(look(at: 3_900) <= 60 && rounds.rings(at: at(4_000)) == at(4_000), "it is back")
    }
}
