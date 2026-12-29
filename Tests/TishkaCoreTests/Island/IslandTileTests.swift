import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Reveal, tiles, chat".
@Suite @MainActor
struct IslandTileTests {
    private func tile(_ id: String, in rig: IslandRig) -> Tile? { rig.snapshot.tiles.first { $0.id == id } }

    @Test func tilesAreRankedAndCappedAtEight() {
        let rig = IslandRig()
        let start = IslandRig.start
        rig.post(.session("old", .working, "reading docs"))
        rig.post(.session("new", .working, "editing main.swift"))
        rig.post(.session("red", .working, badge: .set(Badge(kind: .tests, text: "Tests failed"))))
        rig.post(.session("pr", .done, badge: .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/acme/api/pull/42"))))
        rig.post(.session("fin", .done))
        rig.post(.session("ask", .needsYou, "needs your OK: git push"))
        rig.post(.hands(.done, "Message sent", app: "Mail", turnEnded: true))
        rig.act {
            $0.setCard(Card(id: "m1", kind: .meeting, title: "Standup", at: start.addingTimeInterval(60)))
            $0.setCard(Card(id: "m2", kind: .meeting, title: "Review", at: start.addingTimeInterval(1800)))
            $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: true))
            $0.setCard(Card(id: "focus", kind: .focus, title: "Focus", at: start.addingTimeInterval(720)))
        }
        #expect(rig.snapshot.tiles.isEmpty, "rows are made only while they show")

        rig.handle(.openTile("ask"))   // its card is out of the way
        rig.unfold()
        #expect(rig.snapshot.revealed)
        #expect(rig.snapshot.tiles.map(\.id) == ["ask", "m1", "red", "pr", "others", "new", "old", "hands", "fin"])
        #expect(rig.snapshot.tiles.map(\.kind) == [.waiting, .meeting, .testsFailed, .pr, .others, .working, .working, .task, .done])
        #expect(rig.snapshot.tiles.map(\.status) == ["Needs you", "In 1 min", "Tests failed", "PR #42 ready", "Hide", "Working", "Working",
                                                      "Message sent", "Done · not seen"])
        rig.handle(.openTile("others"))
        #expect(rig.snapshot.tiles.map(\.id) == ["ask", "m1", "red", "pr", "others", "m2", "music", "focus"])
    }

    @Test func everyKindOfTileSaysWhatItIs() {
        let rig = IslandRig()
        rig.post(.session("api", .done))
        rig.post(.session("web", .failed, "the API returned 500", turnEnded: true))
        rig.post(.session("cli", .working, "editing main.swift", title: "Fix the flaky test"))
        rig.post(.session("lib", .working, badge: .set(Badge(kind: .build, text: ""))))
        rig.post(.session("ask", .needsYou, "needs your OK: git push"))
        rig.act {
            $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: false, player: "Spotify"))
            $0.setCard(Card(id: "focus", kind: .focus, title: "Focus", at: IslandRig.start.addingTimeInterval(720), held: ["Water break"]))
        }
        rig.handle(.openTile("ask"))
        rig.unfold()

        #expect(tile("api", in: rig) == Tile(id: "api", kind: .done, mark: .dot(hue: 335), tint: .done, title: "api", status: "Done · not seen"))
        #expect(tile("web", in: rig) == Tile(id: "web", kind: .stopped, mark: .dot(hue: Island.Text.hue("web")), tint: .failed, title: "web",
                                             status: "Stopped · not seen", emphasized: true))
        #expect(tile("cli", in: rig) == Tile(id: "cli", kind: .working, mark: .dot(hue: 240), tint: .working, title: "Fix the flaky test",
                                             subtitle: "cli", status: "Working", activity: "editing main.swift"))
        #expect(tile("lib", in: rig) == Tile(id: "lib", kind: .buildFailed, mark: .icon(.hammer), tint: .failed, title: "lib",
                                             status: "Build failed", emphasized: true))
        #expect(tile("ask", in: rig) == Tile(id: "ask", kind: .waiting, mark: .icon(.question), tint: .attention, title: "ask",
                                             status: "Needs you", activity: "needs your OK: git push", emphasized: true, dismissible: false))
        #expect(tile("music", in: rig) == Tile(id: "music", kind: .music, mark: .icon(.pause), tint: .neutral, title: "Midnight City",
                                               status: "Paused · M83"))
        #expect(tile("focus", in: rig) == Tile(id: "focus", kind: .focus, mark: .icon(.moon), tint: .focus, title: "Focus",
                                               status: "12 min left · 1 held"))

        rig.handle(.openTile("api"))
        rig.handle(.openTile("web"))
        #expect(tile("api", in: rig)?.status == "Done")
        #expect(tile("web", in: rig)?.status == "Stopped")
        #expect(tile("web", in: rig)?.emphasized == false)
        rig.act { $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: true)) }
        #expect(tile("music", in: rig) == Tile(id: "music", kind: .music, mark: .icon(.play), tint: .music, title: "Midnight City",
                                               status: "Playing · M83"))
    }

    @Test func handsApprovalHasItsOwnTile() {
        let rig = IslandRig()
        rig.post(.hands(.needsYou, "Send the message?", confirm: ConfirmRequest(id: "c", deadline: IslandRig.start.addingTimeInterval(120))))
        #expect(rig.island.sessions.tiles == [Tile(id: "hands", kind: .approval, mark: .icon(.shield), tint: .attention, title: "On your Mac",
                                                    status: "Allow or cancel", activity: "Send the message?", emphasized: true, dismissible: false)], "in the menu")
    }

    /// The same words would stand there twice, one under the other.
    @Test func whoseCardIsOpenHasNoRowBelowIt() {
        let rig = IslandRig()
        rig.unfold()
        rig.post(.session("api", .needsYou, "needs your OK: git push"))
        #expect(rig.snapshot.question?.session == "api" && rig.snapshot.tiles.isEmpty && rig.snapshot.summary.isEmpty, "all is not quiet, and it says so above")
        rig.post(.session("web", .working))
        rig.act { $0.setWork(WorkStatus(doing: "Opening Mail", task: "write to Ana", step: 1)) }
        rig.post(.hands(.working, "Opening Mail"))
        #expect(rig.snapshot.tiles.map(\.id) == ["others", "hands", "web"] && rig.snapshot.tiles.first?.title == "2 working", "the card is api's: what his hands do is nowhere else")
        rig.handle(.openTile("api"))
        #expect(rig.snapshot.work != nil && rig.snapshot.tiles.map(\.id) == ["api", "web"] && rig.snapshot.summary == "1 working · 1 needs you")
        rig.act { $0.setWork(nil) }
        #expect(rig.snapshot.tiles.map(\.id) == ["api", "others", "hands", "web"])
    }

    @Test func minutesStayFreshWhileTheTilesShowAndCostNothingOtherwise() {
        let rig = IslandRig()
        rig.post(.session("api", .working, "editing main.swift"))
        rig.to(600)
        #expect(rig.ticks == 0, "a session at work asks nothing of the clock")

        rig.watch = { $0.tiles.first?.status ?? "-" }
        rig.handle(.hover(true))
        rig.to(800)
        #expect(rig.diary == ["600.0 -", "600.0 Working · 10m", "630.0 Working · 11m", "690.0 Working · 12m", "750.0 Working · 13m"])
        #expect(rig.ticks == 3, "one refresh a minute, not one a second")

        rig.post(.session("api", .listening, "on it", newTurn: true))
        #expect(rig.snapshot.tiles.first?.status == "Working", "a new prompt restarts the count")
    }

    @Test func aMeetingCountsDownAndMovesUpTwoMinutesBefore() {
        let rig = IslandRig()
        rig.post(.session("api", .working))
        rig.act { $0.setCard(Card(id: "m", kind: .meeting, title: "Standup", at: IslandRig.start.addingTimeInterval(300))) }
        rig.handle(.hover(true))
        rig.watch = { $0.tiles.map { "\($0.id) \($0.status)" }.joined(separator: ", ") }
        rig.to(1000)
        #expect(rig.diary == [
            "0.0 api Working, m In 5 min",
            "30.0 api Working · 1m, m In 4 min",
            "90.0 api Working · 2m, m In 3 min",
            "150.0 api Working · 3m, m In 2 min",
            "180.0 m In 2 min, api Working · 3m",
            "210.0 m In 1 min, api Working · 4m",
            "270.0 m Now, api Working · 5m",
            "330.0 m Now, api Working · 6m",
            "390.0 m Now, api Working · 7m",
            "450.0 m Now, api Working · 8m",
            "510.0 m Now, api Working · 9m",
            "570.0 m Now, api Working · 10m",
            "630.0 m Now, api Working · 11m",
            "690.0 m Now, api Working · 12m",
            "750.0 m Now, api Working · 13m",
            "810.0 m Now, api Working · 14m",
            "870.0 m Now, api Working · 15m",
            "900.0 api Working · 15m",
            "930.0 api Working · 16m",
            "990.0 api Working · 17m",
        ])
    }

    @Test func badgesComeAndGo() {
        let rig = IslandRig()
        rig.unfold()
        rig.post(.session("api", .working, "running swift test"))
        rig.post(.session("api", .failed, "tests failed", badge: .set(Badge(kind: .tests, text: "Tests failed"))))
        #expect(rig.snapshot.tiles.map(\.kind) == [.testsFailed])
        #expect(rig.take() == [], "a tool that failed mid-turn is nothing to chime about")
        rig.post(.session("api", badge: .clearFailures))
        #expect(rig.snapshot.tiles.map(\.kind) == [.working], "the tests pass again")

        let link = "https://github.com/acme/api/pull/42"
        rig.post(.session("api", .done, badge: .set(Badge(kind: .pr, text: "PR #42 ready", url: link))))
        rig.post(.session("api", badge: .clearFailures))
        #expect(rig.snapshot.tiles.map(\.status) == ["PR #42 ready"], "passing tests do not take a pull request away")
        rig.take()
        rig.handle(.openTile("api"))
        #expect(rig.take() == [.openURL(link)])

        rig.post(IslandEvent(session: "web", project: "web", merged: .init(number: 7)))
        #expect(tile("api", in: rig)?.kind == .pr, "another pull request")
        rig.post(IslandEvent(session: "web", project: "web", merged: .init(number: 42)))
        #expect(tile("api", in: rig) == Tile(id: "api", kind: .done, mark: .dot(hue: 335), tint: .done, title: "api", status: "Done"))

        rig.post(.session("lib", .done, badge: .set(Badge(kind: .pr, text: "PR #9 ready", url: "https://github.com/acme/lib/pull/9"))))
        rig.post(IslandEvent(session: "elsewhere", project: "lib", merged: .init(number: nil)))
        #expect(tile("lib", in: rig)?.kind == .done, "merged without a number: this project's")

        rig.post(.session("lib", badge: .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/acme/lib/pull/42"))))
        rig.post(.session("api", badge: .set(Badge(kind: .pr, text: "PR #42 ready", url: link))))
        rig.post(IslandEvent(session: "api", merged: .init(number: 42)))
        #expect(tile("api", in: rig)?.kind == .done)
        #expect(tile("lib", in: rig)?.kind == .pr, "the same number in another repository is another pull request")
    }

    @Test func newsOfASessionAtRestPutsItBackAmongTheUnseen() {
        let rig = IslandRig()
        rig.post(.session("api", .done))
        rig.handle(.openTile("api"))
        #expect(rig.snapshot.summary == "All quiet", "finished and seen")
        rig.to(500)
        rig.post(.session("api", badge: .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/acme/api/pull/42"))))
        #expect(rig.snapshot.summary == "1 finished")
        rig.to(3600)
        #expect(rig.snapshot.summary == "1 finished", "and it waits a day to be looked at, not ten minutes")
    }

    @Test func onlyWebLinksAreOpened() {
        let rig = IslandRig()
        let soon = IslandRig.start.addingTimeInterval(300)
        rig.act {
            $0.setCard(Card(id: "m1", kind: .meeting, title: "Standup", at: soon, url: "https://meet.example.com/abc"))
            $0.setCard(Card(id: "m2", kind: .meeting, title: "Trap", at: soon, url: "file:///etc/passwd"))
            $0.setCard(Card(id: "m3", kind: .meeting, title: "Trap", at: soon, url: "x-apple.systempreferences:com.apple.preference.security"))
        }
        rig.post(.session("bad", .done, badge: .set(Badge(kind: .pr, text: "PR ready", url: "javascript:alert(1)"))))
        rig.take()
        rig.handle(.openTile("m1"))
        rig.handle(.openTile("m2"))
        rig.handle(.openTile("m3"))
        rig.handle(.openTile("bad"))
        #expect(rig.take() == [.openURL("https://meet.example.com/abc"), .focusSession("bad", app: nil)])
    }

    @Test func cardsAreOpenedDismissedAndBroughtBack() {
        let rig = IslandRig()
        let song = Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: true)
        rig.act { $0.setCard(song) }
        rig.handle(.hover(true))
        rig.handle(.openTile("music"))
        #expect(rig.take() == [.toggleMusic])
        #expect(tile("music", in: rig)?.status == "Playing · M83", "the player says when it has paused")

        rig.handle(.dismissTile("music"))
        #expect(rig.snapshot.tiles.isEmpty)
        #expect(rig.snapshot.line?.text == "Midnight City — M83", "a dismissed card still counts for the line")
        rig.act { $0.setCard(song) }
        #expect(rig.snapshot.tiles.isEmpty, "the same card again is no news")
        rig.act { $0.setCard(Card(id: "music", kind: .music, title: "Wait", note: "M83", playing: true)) }
        #expect(rig.snapshot.tiles.map(\.title) == ["Wait"], "it is back when it changes")

        rig.act { $0.removeCards(.music) }
        #expect(rig.snapshot.tiles.isEmpty)
        #expect(rig.snapshot.line == nil)
    }

    @Test func aCardKeepsTheIdItCameWith() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        let id = " meeting: Weekly sync @ 10:00 "
        rig.act { $0.setCard(Card(id: id, kind: .meeting, title: "Weekly sync", at: IslandRig.start.addingTimeInterval(600))) }
        #expect(rig.snapshot.tiles.map(\.id) == [id])
        rig.act { $0.removeCard(id) }
        #expect(rig.snapshot.tiles.isEmpty, "the feature takes it away by the same id")

        let long = "meeting:" + String(repeating: "x", count: 2000)   // a calendar's identifiers know no limit
        rig.act { $0.setCard(Card(id: long, kind: .meeting, title: "Weekly sync", at: IslandRig.start.addingTimeInterval(600))) }
        #expect(rig.snapshot.tiles.map(\.id) == [long])
        rig.act { $0.removeCard(long) }

        rig.act {
            $0.setCard(Card(id: "", kind: .music, title: "Song"))
            $0.setCard(Card(id: "music", kind: .music, title: "  "))
            $0.setCard(Card(id: "meeting", kind: .meeting, title: "No start"))
        }
        #expect(rig.snapshot.tiles.isEmpty, "nothing without an id, a title, and for a meeting its start")
    }

    @Test func heldBackSaysWhatWasHeldAndGoes() {
        let rig = IslandRig()
        let held = Card(id: "focus", kind: .focus, title: "Held back", held: ["Water break", "Stand up", "Battery at 20%"])
        rig.act { $0.setCard(held) }
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles == [Tile(id: "focus", kind: .heldBack, mark: .icon(.moon), tint: .focus, title: "Focus",
                                             status: "Held back · 3", activity: "Water break · Stand up · Battery at 20%")])
        #expect(rig.snapshot.line == nil, "what is over has no line")

        rig.watch = { $0.line?.text ?? "-" }
        rig.handle(.openTile("focus"))
        #expect(rig.snapshot.tiles.isEmpty)
        rig.to(20)
        #expect(rig.diary == ["0.0 -", "0.0 Water break", "4.0 Stand up", "8.0 Battery at 20%", "12.0 -"])

        rig.act { $0.setCard(held) }
        #expect(rig.snapshot.tiles.isEmpty, "said once: the same card again brings nothing back")
        rig.act { $0.setCard(Card(id: "focus", kind: .focus, title: "Focus", at: rig.now.addingTimeInterval(1500))) }
        #expect(rig.snapshot.tiles.map(\.status) == ["25 min left"], "the next timer does")
    }

    @Test func theSummaryCountsWhatMatters() {
        let rig = IslandRig()
        #expect(rig.snapshot.summary == "All quiet")
        rig.post(.session("a", .working))
        rig.post(.session("b", .working))
        rig.post(.session("c", .needsYou, "needs your OK"))
        rig.handle(.openTile("c"))
        #expect(rig.snapshot.summary == "2 working · 1 needs you" && rig.island.sessions.summary == rig.snapshot.summary)
        rig.post(.session("a", .done))
        #expect(rig.snapshot.summary == "1 working · 1 needs you · 1 finished")
    }

    /// Two that wait, one at work, four that finished, and his own last task: three rows instead of eight.
    @Test func onlyWhoWantsTheUserHasARowOfTheirOwn() {
        let rig = IslandRig()
        rig.post(.session("work", .working))
        for id in ["d1", "d2", "d3", "d4"] { rig.post(.session(id, .done)) }
        rig.post(.hands(.done, "Pawn e2 to e4", app: "Google Chrome", turnEnded: true))
        rig.post(.session("ask1", .needsYou, "needs your OK"))
        rig.post(.session("ask2", .needsYou, "needs your OK"))
        rig.handle(.openTile("ask1"))
        rig.handle(.openTile("ask2"))
        #expect(rig.snapshot.summary == "1 working · 2 need you · 4 finished", "at rest it counts everyone")
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.id) == ["ask2", "ask1", "others"])
        #expect(rig.snapshot.tiles.last == Tile(id: "others", kind: .others, mark: .icon(.folded), tint: .neutral,
                                               title: "1 working · 4 finished · 1 at rest", status: "Show", dismissible: false))
        #expect(rig.snapshot.summary == "2 need you", "the rest is said in their row")
        #expect(rig.island.sessions.tiles.count == 8 && !rig.island.sessions.tiles.contains { $0.kind == .others }, "the menu has them all")
        rig.handle(.openTile("others"))
        #expect(rig.snapshot.tiles.map(\.id) == ["ask2", "ask1", "others", "work", "hands", "d4", "d3", "d2", "d1"], "all it counts")
        rig.handle(.openTile("others"))

        rig.post(.session("d1", badge: .set(Badge(kind: .pr, text: "PR #42 ready"))))
        rig.post(.session("d2", .failed, turnEnded: true))
        #expect(rig.snapshot.tiles.map(\.id) == ["ask2", "ask1", "d1", "d2", "others"], "a pull request, and one that stopped, come out")
        rig.handle(.openTile("d2"))
        #expect(rig.snapshot.tiles.map(\.id) == ["ask2", "ask1", "d1", "others"], "seen, it wants nothing any more")
        #expect(rig.snapshot.tiles.last?.title == "1 working · 2 finished · 2 at rest")
    }

    @Test func theOthersUnfoldUntilTheTilesFold() {
        let rig = IslandRig()
        rig.act { $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", playing: true)) }
        rig.post(.session("done", .done))
        rig.post(.session("work", .working))
        rig.take()
        rig.handle(.openTile("others"))
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.map(\.id) == ["others", "music"], "there was no row to click before")
        #expect(rig.snapshot.summary.isEmpty, "all is not quiet, and their row says so")
        rig.handle(.openTile("others"))
        #expect(rig.snapshot.tiles.map(\.id) == ["others", "work", "done", "music"] && rig.snapshot.tiles.first?.status == "Hide")
        #expect(rig.take() == [], "nothing is brought forward, and nobody counts as seen")
        rig.handle(.openTile("others"))
        #expect(rig.snapshot.tiles.map(\.id) == ["others", "music"])

        rig.handle(.openTile("others"))
        rig.handle(.hover(false))
        rig.pass(0.2)
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.count == 4, "the pointer only brushed the edge")
        rig.handle(.hover(false))
        rig.late(5)
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.count == 2, "it was away, even if nobody has ticked since")
        rig.handle(.openTile("others"))
        rig.handle(.hover(false))
        rig.pass(5)
        rig.act { $0.reveal(for: 5) }
        #expect(rig.snapshot.tiles.count == 2)
    }

    @Test func oneAloneIsNotFoldedAndAllAtRestIsQuiet() {
        let rig = IslandRig()
        rig.handle(.hover(true))
        rig.post(.session("a", .done))
        #expect(rig.snapshot.tiles.map(\.id) == ["a"] && rig.snapshot.summary == "1 finished")
        rig.post(.session("b", .done))
        #expect(rig.snapshot.tiles.map(\.title) == ["2 finished"] && rig.snapshot.summary.isEmpty)
        rig.handle(.openTile("a"))
        rig.handle(.openTile("b"))
        #expect(rig.snapshot.tiles.map(\.title) == ["2 at rest"] && rig.snapshot.summary == "All quiet")
    }

    @Test func whoIsCrowdedOutIsStillCounted() {
        let rig = IslandRig()
        for index in 1...8 { rig.post(.session("red\(index)", .working, badge: .set(Badge(kind: .tests, text: "Tests failed")))) }
        rig.post(.session("a", .done))
        rig.post(.session("b", .done))
        rig.handle(.hover(true))
        #expect(rig.snapshot.tiles.count == 8 && !rig.snapshot.tiles.contains { $0.kind == .others })
        #expect(rig.snapshot.summary == "8 working · 2 finished")
    }

    @Test func minutesNobodySeesCostNothing() {
        let rig = IslandRig()
        rig.post(.session("a", .working))
        rig.post(.session("b", .working))
        rig.handle(.hover(true))
        rig.to(280)
        #expect(rig.ticks == 0)
        rig.handle(.openTile("others"))
        rig.to(400)
        #expect(rig.ticks == 2)
    }

    @Test func theSummaryCountsInRussianToo() {
        #expect([1, 2, 5, 11, 21, 22].map(Island.Tiles.Russian.working)
                == ["1 работает", "2 работают", "5 работают", "11 работают", "21 работает", "22 работают"])
        #expect([1, 3, 12, 101].map(Island.Tiles.Russian.waiting) == ["1 ждёт вас", "3 ждут вас", "12 ждут вас", "101 ждёт вас"])
        #expect([1, 4, 7, 14, 31].map(Island.Tiles.Russian.finished)
                == ["1 завершена", "4 завершены", "7 завершено", "14 завершено", "31 завершена"])
    }

    @Test func theTilesFoldSoonAfterThePointerLeaves() {
        let rig = IslandRig()
        rig.watch = { $0.revealed ? "shown" : "hidden" }
        rig.post(.session("api", .working))
        rig.handle(.hover(true))
        rig.to(60)
        rig.handle(.hover(false))
        rig.to(60.2)
        rig.handle(.hover(true))
        rig.to(70)
        rig.handle(.hover(false))
        rig.to(80)
        rig.act { $0.reveal(for: 5) }
        rig.to(100)
        rig.act { $0.reveal(for: .infinity); $0.reveal(for: .nan); $0.reveal(for: -3) }
        #expect(rig.diary == ["0.0 hidden", "0.0 shown", "70.4 hidden", "80.0 shown", "85.0 hidden"])
        #expect(rig.snapshot.tiles.isEmpty)
        #expect(rig.island.stirredAt == IslandRig.start, "the pointer passing by does not stir him")
    }
}
