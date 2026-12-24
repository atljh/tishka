import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Mood".
@Suite @MainActor
struct IslandMoodTests {
    private enum Step { case push(Mood), base(Mood) }

    /// Runs the queue the way `Island` does: call it when something happens and when it asked to
    /// be called, and write down every mood it enters with the second it did.
    private func play(_ script: [(at: TimeInterval, Step)], until end: TimeInterval = 60) -> [String] {
        let start = IslandRig.start
        var queue = Island.MoodQueue()
        var base = Mood.idle
        var script = script[...]
        var shown = queue.current
        var log: [String] = []
        var due: Date?
        while true {
            let input = script.first.map { start.addingTimeInterval($0.at) }
            guard let now = [input, due].compactMap({ $0 }).min(), now <= start.addingTimeInterval(end) else { return log }
            while let first = script.first, start.addingTimeInterval(first.at) <= now {
                switch first.1 {
                case .push(let mood): queue.push(mood)
                case .base(let mood): base = mood
                }
                script.removeFirst()
            }
            due = queue.advance(base: base, now: now)
            if let due { #expect(due > now) }
            if queue.current != shown {
                #expect(queue.previous == shown)
                #expect(queue.since == now)
                shown = queue.current
                log.append("\(String(format: "%.1f", now.timeIntervalSince(start))) \(shown)")
            }
        }
    }

    @Test func prioritiesAreTheReferences() {
        #expect(Mood.allCases.map(Island.MoodQueue.priority) == [0, 1, 1, 4, 2, 3, 0, 2])
    }

    @Test func aMomentPlaysAndGivesWayToWhatHeIsDoing() {
        #expect(play([(0, .push(.done))]) == ["0.0 done", "2.6 idle"], "rest gives way at once")
        #expect(play([(0, .push(.failed))]) == ["0.0 failed", "2.8 idle"])
        #expect(play([(0, .push(.dance))]) == ["0.0 dance", "8.0 idle"])
        #expect(play([(0, .base(.working)), (10, .push(.done))]) == ["0.0 working", "10.0 done", "12.6 working"],
                "the same work still going on underneath does not cut it short")
    }

    @Test func nothingShowsForLessThanItsMinimum() {
        #expect(play([(0, .base(.listening)), (0.5, .base(.idle))]) == ["0.0 listening", "1.2 idle"])
        #expect(play([(0, .base(.working)), (0.2, .push(.done)), (0.3, .base(.idle))]) == ["0.0 working", "1.2 done", "3.8 idle"])
    }

    @Test func theQueueKeepsTwoAndPlaysTheMostImportantFirst() {
        #expect(play([(0, .base(.working)), (0.2, .push(.done)), (0.2, .push(.failed)), (0.3, .base(.idle))])
                == ["0.0 working", "1.2 failed", "4.0 idle"], "done was queued before failed and is stale")
        #expect(play([(0, .base(.working)), (0.1, .push(.done)), (0.1, .push(.failed)), (0.1, .push(.dance))])
                == ["0.0 working", "1.2 failed", "2.4 dance", "10.4 working"], "a queued moment cuts the one before it short")
        #expect(play([(0, .base(.working)), (0.1, .push(.failed)), (0.1, .push(.done)), (0.1, .push(.dance))])
                == ["0.0 working", "1.2 done", "2.4 dance", "10.4 working"], "a third pushes the oldest out")
        #expect(play([(0, .base(.working)), (5, .push(.done)), (5, .push(.done)), (5.5, .push(.done))])
                == ["0.0 working", "5.0 done", "7.6 working"], "repeats count once")
    }

    @Test func aQuestionOutranksEverything() {
        #expect(play([(0, .base(.needsYou)), (1, .push(.done)), (2, .push(.dance)), (5, .base(.working))])
                == ["0.0 needsYou", "5.0 working"], "while a question waits nothing else gets a turn")
        #expect(play([(0, .push(.done)), (0.5, .base(.needsYou))]) == ["0.0 done", "1.2 needsYou"])
    }

    @Test func somethingNewToDoCutsAMomentShort() {
        #expect(play([(0, .push(.dance)), (3, .base(.listening))]) == ["0.0 dance", "3.0 listening"],
                "he listens when the user starts to talk, even mid-dance")
        #expect(play([(0, .push(.done)), (0.4, .base(.working))]) == ["0.0 done", "1.2 working"])
    }

    @Test func heDozesOffAfterFiveQuietMinutesAndWakesForAnything() {
        let rig = IslandRig()
        rig.watch = { "\($0.mood) \($0.line?.text ?? "-")" }
        rig.to(400)
        #expect(rig.snapshot.line == StatusLine(kind: .asleep, icon: .moon, tint: .neutral, text: "zzz"))
        #expect(rig.snapshot.previousMood == .idle)
        #expect(rig.snapshot.moodSince == IslandRig.start.addingTimeInterval(300))

        rig.post(.nudge("Stretch your legs", icon: .figure))
        #expect(rig.island.stirredAt == rig.now)
        rig.rest()
        #expect(rig.diary == ["0.0 idle -", "300.0 sleep -", "303.5 sleep zzz", "400.0 idle Stretch your legs", "404.0 idle -",
                              "700.0 sleep -", "703.5 sleep zzz"])
        #expect(rig.ticks == 5, "asleep, zzz, the nudge over, asleep, zzz: nothing else needs the clock")
    }

    @Test func heDoesNotDozeOffWhileHeReadsAloud() {
        let rig = IslandRig()
        rig.watch = { "\($0.mood)" }
        rig.act {
            $0.chatHeard("Tell me a story")
            $0.chatReplyBegan()
            $0.chatReply(appending: "Once upon a time…")
            $0.chatReplyEnded()
            $0.setSpeaking(true)
        }
        rig.to(1000)
        rig.act { $0.setSpeaking(false) }
        rig.rest()
        #expect(rig.diary == ["0.0 idle", "0.0 working", "1.2 idle", "1300.0 sleep"], "five minutes after his last word, not mid-sentence")
    }

    @Test func theMoodFollowsWhatHeIsDoing() {
        let rig = IslandRig()
        rig.watch = { "\($0.mood)" }
        rig.act { $0.setDictating(true) }
        rig.to(3)
        rig.act { $0.setDictating(false) }
        rig.to(5)
        rig.act { $0.setWork(WorkStatus(doing: "Opening Mail", task: "Send Anna the notes", step: 1)) }
        #expect(rig.snapshot.work == WorkStatus(doing: "Opening Mail", task: "Send Anna the notes", step: 1))
        #expect(rig.snapshot.isOpen)
        rig.to(9)
        rig.act { $0.setWork(nil) }
        rig.to(10)
        rig.act { $0.openChat(typing: false); $0.chatListening(true) }
        rig.to(12)
        rig.act { $0.chatListening(false); $0.chatHeard("What's next?"); $0.chatReplyBegan() }
        rig.to(15)
        rig.act { $0.chatReplyEnded() }
        rig.to(20)
        rig.post(.session("api", .working, "editing main.swift"))
        rig.to(30)
        rig.post(.session("api", .done))
        rig.to(40)
        #expect(rig.diary == ["0.0 idle", "0.0 listening", "3.0 idle", "5.0 working", "9.0 idle", "10.0 listening", "12.0 working",
                              "15.0 idle", "20.0 working", "30.0 done", "32.6 idle"])
        #expect(rig.take() == [.chime(.done)], "the chat's own replies never chime")
    }

    @Test func aDanceFromTheMenuPlaysInFull() {
        let rig = IslandRig()
        rig.watch = { "\($0.mood)" }
        rig.post(.session("api", .working, "editing main.swift"))
        rig.to(2)
        rig.post(IslandEvent(mood: .dance, text: "Dance break!"))
        #expect(rig.snapshot.line == StatusLine(kind: .message, icon: .note, tint: .accent, text: "Dance break!"))
        rig.to(20)
        #expect(rig.diary == ["0.0 idle", "0.0 working", "2.0 dance", "10.0 working"])
        #expect(rig.take() == [])
    }
}
