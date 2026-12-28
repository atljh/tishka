import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Status line".
@Suite @MainActor
struct IslandLineTests {
    private static let text: (IslandSnapshot) -> String = { $0.line?.text ?? "-" }
    private static let whole: (IslandSnapshot) -> String = { snapshot in
        snapshot.line.map { [$0.kind.rawValue, $0.text, $0.meta].compactMap { $0 }.joined(separator: " | ") } ?? "-"
    }

    @Test func threeNudgesInARowShowFourSecondsEach() {
        let rig = IslandRig()
        rig.watch = Self.text
        rig.post(.nudge("Drink some water", icon: .glass))
        rig.post(.nudge("Stretch your legs", icon: .figure))
        rig.post(.nudge("Battery at 20%", icon: .bolt))
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .glass, tint: .neutral, text: "Drink some water"))
        rig.rest()
        #expect(rig.diary == ["0.0 -", "0.0 Drink some water", "4.0 Stretch your legs", "8.0 Battery at 20%", "12.0 -", "303.5 zzz"])
    }

    @Test func theQueueHoldsThreeAndTheOldestGivesWay() {
        let rig = IslandRig()
        rig.watch = Self.text
        for number in 1...5 { rig.post(.nudge("nudge \(number)")) }
        rig.to(20)
        #expect(rig.diary == ["0.0 -", "0.0 nudge 1", "0.0 nudge 2", "0.0 nudge 3", "4.0 nudge 4", "8.0 nudge 5", "12.0 -"])
    }

    @Test func nothingIsSaidUnderAnOpenCardAndNothingIsLost() {
        let rig = IslandRig()
        rig.watch = Self.text
        rig.post(.session("api", .needsYou, "needs your OK"))
        rig.to(1)
        rig.post(.nudge("Drink some water"))
        rig.post(.session("web", .done))
        #expect(rig.snapshot.line == nil)
        #expect(rig.snapshot.mood == .needsYou, "while a question waits nothing else gets the mood")
        #expect(rig.take() == [.chime(.needsYou), .chime(.done)], "but the chime still plays")

        rig.to(25)
        #expect(rig.diary == ["0.0 -", "12.0 Drink some water", "16.0 web · Done", "20.0 Needs you · api"])
        rig.post(.session("api", .working, "running git push"))
        #expect(rig.snapshot.line == nil)
    }

    /// The line would come only once the chat has folded: about something long read, or about the task before the last.
    @Test func whatHisHandsDidIsNotSaidAgainAfterTheChat() {
        let rig = IslandRig()
        rig.watch = Self.text
        rig.act { $0.openChat(typing: true) }
        rig.post(.hands(.done, "Written.", meta: "3 steps"))
        #expect(rig.take() == [.session(true), .chime(.done)])
        rig.to(5)
        rig.handle(.closeChat)
        rig.post(.hands(.done, "Written.", meta: "3 steps"))
        rig.to(20)
        #expect(rig.diary == ["0.0 -", "5.0 Written.", "9.0 -"], "without the chat there is only the line to say it")
    }

    @Test func howATaskEndedIsNoNewsOnceTheNextHasBegun() {
        let rig = IslandRig()
        rig.watch = Self.text
        rig.post(.nudge("Drink some water"))
        rig.post(.hands(.done, "Written.", meta: "3 steps"))
        rig.to(5)
        rig.act { $0.setWork(WorkStatus(doing: "Looking at TextEdit", task: "write more", step: 1)) }   // it covers the line
        rig.to(7)
        rig.post(IslandEvent(session: SessionID.hands, text: "You stopped me.", interrupted: true))
        rig.act { $0.setWork(nil) }
        rig.to(20)
        #expect(rig.diary == ["0.0 -", "0.0 Drink some water", "4.0 Written.", "5.0 -"])

        rig.post(.hands(.done, "Written."))
        rig.post(.nudge("Stretch your legs"))
        rig.to(22)
        rig.post(IslandEvent(session: SessionID.hands, text: "You stopped me.", interrupted: true))
        rig.to(40)
        #expect(rig.diary.suffix(3) == ["20.0 Written.", "22.0 Stretch your legs", "26.0 -"], "what stood behind it has its own four seconds")
    }

    @Test func dictationOutranksAMessageWhichOutranksWhatLasts() {
        let rig = IslandRig()
        rig.watch = Self.whole
        rig.act { $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: true)) }
        #expect(rig.snapshot.line == StatusLine(kind: .lasting, icon: .note, tint: .music, text: "Midnight City — M83"))
        rig.to(10)
        rig.post(.nudge("Drink some water"))
        rig.to(11)
        rig.act { $0.setDictating(true) }
        #expect(rig.snapshot.line == StatusLine(kind: .dictating, icon: .mic, tint: .listening, text: "Dictating", meta: "0:00"))
        #expect(rig.snapshot.mic)
        let before = rig.ticks
        rig.to(14.5)
        #expect(rig.ticks - before == 3, "once a second, and only while dictating")
        rig.act { $0.setDictating(false) }
        #expect(!rig.snapshot.mic)
        rig.to(30)
        rig.act { $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: false)) }
        #expect(rig.diary == [
            "0.0 -", "0.0 lasting | Midnight City — M83", "10.0 message | Drink some water",
            "11.0 dictating | Dictating | 0:00", "12.0 dictating | Dictating | 0:01", "13.0 dictating | Dictating | 0:02",
            "14.0 dictating | Dictating | 0:03", "14.5 message | Drink some water", "18.5 lasting | Midnight City — M83", "30.0 -",
        ])
    }

    @Test func aLongDictationCountsMinutes() {
        let rig = IslandRig()
        rig.act { $0.setDictating(true) }
        rig.to(67)
        #expect(rig.snapshot.line?.meta == "1:07")
        rig.act { $0.setDictating(true) }
        rig.to(68)
        #expect(rig.snapshot.line?.meta == "1:08", "starting twice does not restart the count")
    }

    @Test func theSoonestMeetingStaysInTheLineUntilTenMinutesAfterItStarted() {
        let rig = IslandRig()
        rig.watch = Self.whole
        rig.act {
            $0.setCard(Card(id: "later", kind: .meeting, title: "Review", at: IslandRig.start.addingTimeInterval(1200)))
            $0.setCard(Card(id: "soon", kind: .meeting, title: "Standup", at: IslandRig.start.addingTimeInterval(300)))
        }
        rig.handle(.dismissTile("soon"))   // its tile is put away: the line still counts down to it
        #expect(rig.snapshot.line == StatusLine(kind: .lasting, icon: .clock, tint: .meeting, text: "Standup", meta: "in 5m"))
        rig.to(905)
        #expect(rig.diary == [
            "0.0 -", "0.0 lasting | Standup | in 5m", "30.0 lasting | Standup | in 4m", "90.0 lasting | Standup | in 3m",
            "150.0 lasting | Standup | in 2m", "210.0 lasting | Standup | in 1m", "270.0 lasting | Standup | now",
            "900.0 lasting | Review | in 5m",
        ])
        #expect(rig.ticks == 7, "a minute counter costs one tick a minute while it shows, and he dozed off at 300")
    }

    @Test func theFocusTimerAndThenTheSong() {
        let rig = IslandRig()
        rig.act {
            $0.setCard(Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: true))
            $0.setCard(Card(id: "focus", kind: .focus, title: "Focus", at: IslandRig.start.addingTimeInterval(720)))
        }
        #expect(rig.snapshot.line == StatusLine(kind: .lasting, icon: .timer, tint: .focus, text: "Focus", meta: "12m left"))
        rig.to(31)
        #expect(rig.snapshot.line?.meta == "11m left")
        rig.act { $0.setCard(Card(id: "focus", kind: .focus, title: "Held back", held: ["Water break"])) }
        #expect(rig.snapshot.line?.text == "Midnight City — M83", "what is over does not hold the line")
        rig.act { $0.removeCard("music") }
        #expect(rig.snapshot.line == nil)
    }

    @Test func aTurnThatEndsIsSaidOnceAndToolActivityNever() {
        let rig = IslandRig()
        rig.watch = Self.whole
        rig.post(.session("api", .working, "reading Package.swift"))
        rig.post(.session("api", .working, "running swift build"))
        #expect(rig.snapshot.line == nil, "tool activity lives in the tile")
        rig.to(5)
        rig.post(.session("api", .done, "all green"))
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .check, tint: .done, text: "api · Done"))
        rig.to(20)
        #expect(rig.diary == ["0.0 -", "5.0 message | api · Done", "9.0 -"])
    }

    @Test func aNudgeTakesTheColourOfHisMoodUnlessItHasItsOwn() {
        let rig = IslandRig()
        rig.post(.nudge("Plain"))
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .dot, tint: .neutral, text: "Plain"))
        rig.post(.session("api", .working, "editing"))
        #expect(rig.snapshot.line?.tint == .working)
        rig.to(4)
        rig.post(.nudge("An update is out", mood: .done))
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .check, tint: .done, text: "An update is out"))
        #expect(rig.take() == [.chime(.done)])
        #expect(rig.snapshot.mood == .done)
    }

    @Test func aNudgeThatWaitedTooLongIsNoLongerNews() {
        let rig = IslandRig()
        rig.handle(.tapBar)
        rig.handle(.typing(true))
        rig.post(.nudge("Standup in 2 minutes"))
        rig.to(1)
        rig.post(.nudge("Drink some water"))
        rig.to(300)
        #expect(rig.snapshot.line == nil, "the user is writing")
        rig.handle(.closeChat)
        #expect(rig.snapshot.line?.text == "Drink some water", "five minutes old is too old; a second younger is still news")
    }

    @Test func soundsOffMeansNoChimes() {
        let rig = IslandRig(sounds: false)
        rig.post(.session("api", .needsYou, "needs your OK"))
        rig.post(.session("web", .done))
        rig.post(.session("cli", .failed, turnEnded: true))
        rig.to(100)
        #expect(rig.take() == [])
        #expect(rig.snapshot.waitingCount == 1, "everything else works the same")
    }
}
