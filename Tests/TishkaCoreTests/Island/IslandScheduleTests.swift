import Foundation
import Observation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Sounds, persistence, time": the island never starts a timer. It says when it
/// next needs `tick()`, and that has to be enough. Every test here moves time through `IslandRig`,
/// which calls `tick()` only when the island asked and checks that nothing was due earlier.
@Suite @MainActor
struct IslandScheduleTests {
    @Test func atRestNothingIsScheduledButHisNap() {
        let rig = IslandRig()
        #expect(rig.next == IslandRig.start.addingTimeInterval(300))
        rig.rest()
        #expect(rig.ticks == 2, "asleep, then zzz, then nothing for ever")
    }

    @Test func wiredOneEffectAtATimeTheIslandStillSaysWhenToCallIt() {
        let island = Island(now: { IslandRig.start })
        var scheduled: [Date?] = []
        island.effects.chime = { _ in }
        island.effects.schedule = { scheduled.append($0) }
        #expect(scheduled == [IslandRig.start.addingTimeInterval(300)])
        #expect(island.tick() == IslandRig.start.addingTimeInterval(300))
    }

    @Test func anHourOfWorkNeedsNoTickAtAll() {
        let rig = IslandRig()
        for minute in 0..<60 {
            rig.to(Double(minute) * 60)
            rig.post(.session("api", .working, "editing file \(minute).swift"))
        }
        #expect(rig.ticks == 0)
        rig.rest()
        #expect(rig.ticks == 2, "half an hour of silence later the session goes and he dozes off")
        #expect(rig.snapshot.line?.text == "zzz")
    }

    @Test func observersHearOnlyOfWhatChanged() {
        let rig = IslandRig()
        rig.post(.session("api", .working, "editing a.swift"))
        nonisolated(unsafe) var changes = 0
        func watch() {
            withObservationTracking { _ = rig.island.snapshot } onChange: { changes += 1 }
        }
        watch()
        rig.to(50)
        rig.post(.session("api", .working, "editing b.swift"))
        rig.island.tick()
        rig.island.tick()
        #expect(changes == 0, "at rest, what a session is doing is in no part of the snapshot")
        #expect(rig.island.stirredAt == rig.now, "the mascot hears of it another way")

        rig.post(.session("api", .done))
        #expect(changes == 1)
    }

    @Test func anEffectThatComesStraightBackFindsEverythingInOrder() {
        let rig = IslandRig()
        let deadline = IslandRig.start.addingTimeInterval(120)
        var seen: [Question.Kind?] = []
        // Hands answers in the same breath as it is told.
        rig.island.effects.answerConfirm = { [unowned rig] _, approved in
            seen.append(rig.snapshot.question?.kind)
            rig.island.post(.hands(.working, approved ? "thanks, going ahead" : "ok, not doing that"))
        }
        rig.post(.hands(.needsYou, "Send it?", confirm: ConfirmRequest(id: "c", deadline: deadline)))
        rig.to(2)
        rig.handle(.answer(true))
        #expect(seen == [.confirm(asked: IslandRig.start, deadline: deadline, answered: true)], "the snapshot was settled before the effect ran")
        #expect(rig.snapshot.question == nil)
        #expect(rig.snapshot.mood == .working)
        rig.rest()
        #expect(rig.snapshot.mood == .sleep)
    }

    /// The clock goes back an hour, by hand or by a time server: what was to last for seconds must not last that hour.
    @Test func aClockSetBackHoldsNothingUp() {
        let shows: [(name: String, show: (Island) -> Void)] = [
            ("a line", { $0.post(.nudge("Time for some water")) }),
            ("a mood", { $0.post(IslandEvent(mood: .dance)) }),
            ("the tiles", { $0.reveal() }),
            ("the mirror", { $0.cameraCheck() }),
            ("a notice", { $0.chatNotice("I didn't catch that.") }),
            ("a reply", { $0.chatHeard("Hi"); $0.chatReplyBegan(); $0.chatReply(appending: "Hello."); $0.chatReplyEnded() }),
            ("a question's card", { $0.post(.session("api", .needsYou, "needs your OK: git push")) }),
        ]
        for (name, show) in shows {
            let rig = IslandRig(sounds: false), quiet = rig.snapshot
            rig.act(show)
            #expect(rig.snapshot != quiet, "\(name)")
            rig.setBack(3600)
            rig.pass(name == "a question's card" ? 20 : 90)   // it comes back to remind the user
            let now = rig.snapshot
            #expect(!now.revealed && !now.mirror && now.chat == nil && now.question == nil, "\(name)")
            if name != "a question's card" { #expect(now.line == nil && now.mood == .idle, "\(name)") }
        }
    }

    /// Whatever happens to the island, in whatever order: it names the next moment it needs,
    /// never one that has passed, and it comes to rest.
    @Test(arguments: 1...16) func whateverHappensTheScheduleHolds(seed: Int) throws {
        var dice = IslandDice(seed: UInt64(seed))
        let directory = seed % 4 == 0 ? try IslandTestHome.scratch() : nil
        defer { if let directory { try? FileManager.default.removeItem(at: directory) } }
        let rig = IslandRig(stateFile: directory?.appendingPathComponent("state.json"))
        var dictating = false
        for _ in 0..<300 {
            rig.pass(dice.pick(dictating ? [0, 0.05, 0.3, 1.5, 7] : [0, 0, 0.05, 0.3, 0.7, 1.5, 3, 7, 13, 31, 120, 700, 2500]))
            if dice.chance(20) { rig.sleep(dice.pick([1, 45, 2000, 30_000])) }
            if dice.chance(40) { rig.setBack(dice.pick([1, 45, 3600, 86_400])) }
            happen(to: rig, &dice, &dictating)
            check(rig.snapshot)
        }
        rig.act { $0.setDictating(false); $0.setSpeaking(false) }
        rig.handle(.hover(false))
        rig.rest()
        check(rig.snapshot)
        Island.StateFile.queue.sync {}
    }

    private func check(_ snapshot: IslandSnapshot, _ location: SourceLocation = #_sourceLocation) {
        #expect(snapshot.tiles.count { $0.kind != .others } <= 8, sourceLocation: location)
        #expect(snapshot.revealed || snapshot.tiles.isEmpty, sourceLocation: location)
        #expect(Set(snapshot.tiles.map(\.id)).count == snapshot.tiles.count, sourceLocation: location)
        #expect(snapshot.tiles.allSatisfy { !$0.title.isEmpty && !$0.status.isEmpty && $0.title.count <= 60 }, sourceLocation: location)
        #expect((snapshot.line?.text.count ?? 1) <= 80 && snapshot.line?.text.isEmpty != true, sourceLocation: location)
        if let question = snapshot.question {
            let asks = if case .confirm = question.kind { true } else { false }
            #expect(!question.text.isEmpty && (asks ? question.text.unicodeScalars.count <= 500 : question.text.count <= 240), sourceLocation: location)
        }
        #expect(snapshot.question == nil || snapshot.waitingCount > 0, sourceLocation: location)
        let above = snapshot.question?.session ?? (snapshot.work == nil ? "" : SessionID.hands)
        #expect(!snapshot.tiles.contains { $0.id == above }, "said once", sourceLocation: location)
        // An empty field that only stays is no card.
        let says = snapshot.chat.map { $0.heard?.isEmpty == false || $0.notice?.isEmpty == false || !$0.reply.isEmpty || $0.replying || $0.listening } ?? false
        if snapshot.question != nil || snapshot.work != nil || says {
            #expect(snapshot.line == nil || snapshot.line?.kind == .dictating, "nothing is said under an open card", sourceLocation: location)
        }
    }

    private func happen(to rig: IslandRig, _ dice: inout IslandDice, _ dictating: inout Bool) {
        let sessions = ["api", "web", "cli", SessionID.hands, SessionID.agent("codex", key: "1f"), "music"]
        let ids = sessions + ["m0", "m1", "focus", "nothing"]
        switch dice.below(40) {
        case 0..<16:
            var event = IslandEvent(session: dice.chance(8) ? dice.pick([nil, SessionID.ambient, ""]) : dice.pick(sessions))
            event.mood = dice.chance(4) ? nil : dice.pick(Mood.allCases)
            event.text = dice.pick([nil, nil, "editing main.swift", "running swift test", "needs your OK: git push", " ",
                                    String(repeating: "long ", count: 80)])
            event.meta = dice.chance(6) ? "6 steps" : nil
            event.icon = dice.chance(8) ? dice.pick(LineIcon.allCases) : nil
            event.agent = dice.chance(3) ? "Codex" : nil
            event.project = dice.chance(5) ? nil : dice.pick(["api", "web", "Mail"])
            event.title = dice.chance(3) ? "Fix the login" : nil
            event.newTurn = dice.chance(8)
            event.turnEnded = dice.chance(3)
            event.interrupted = dice.chance(15)
            event.sessionEnded = dice.chance(15)
            event.keepsWaiting = dice.chance(6)
            if dice.chance(6) {
                let badges: [BadgeChange] = [.clearFailures, .set(Badge(kind: .tests, text: "Tests failed")), .set(Badge(kind: .build, text: "")),
                                             .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/acme/api/pull/42"))]
                event.badge = dice.pick(badges)
            }
            if dice.chance(12) { event.merged = .init(number: dice.pick([nil, 42, 7])) }
            if dice.chance(5) {
                let left: TimeInterval = dice.pick([-5, 0.3, 5, 60, 120])
                event.confirm = ConfirmRequest(id: "c\(dice.below(3))", deadline: rig.now.addingTimeInterval(left))
            }
            if dice.chance(10) {
                let accessibility = dice.chance(2)
                event.setup = SetupState(accessibility: accessibility, screen: dice.chance(2))
            }
            rig.post(event)
        case 16..<21:
            let at = rig.now.addingTimeInterval(dice.pick([-700, -30, 30, 100, 400, 3000]))
            let (which, flag, id) = (dice.below(2), dice.chance(2), dice.pick(ids))
            let cards = [
                Card(id: "m\(which)", kind: .meeting, title: "Standup", at: at, url: "https://meet.example.com/x"),
                Card(id: "focus", kind: .focus, title: "Focus", at: flag ? nil : at, held: ["Water break", "Stand up"]),
                Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: flag),
            ]
            let card = dice.pick(cards)
            switch dice.below(5) {
            case 0: rig.act { $0.removeCard(id) }
            case 1: rig.act { $0.removeCards(card.kind) }
            default: rig.act { $0.setCard(card) }
            }
        case 21..<31:
            let (flag, id) = (dice.chance(2), dice.pick(ids))
            let actions: [IslandAction] = [
                .hover(true), .hover(false), .hover(flag), .tapBar, .openTile(id), .dismissTile(id), .openTile(SessionID.others),
                .openQuestion, .answer(true), .answer(false), .stopWork, .sendChat("What's next?"), .typing(true), .typing(false),
                .stopReply, .talk, .closeChat, .stopHandsFree, .menu,
            ]
            rig.handle(dice.pick(actions))
        default:
            let on = dice.chance(2)
            let seconds = dice.pick([0.5, 5, 30, -1, .infinity])
            switch dice.below(18) {
            case 0: rig.act { $0.setWork(on ? WorkStatus(doing: "Opening Mail", task: "Send the notes", step: 2) : nil) }
            case 1: rig.act { $0.setHandsFree(on) }
            case 2:
                dictating = on
                rig.act { $0.setDictating(on) }
            case 3: rig.act { $0.setLevel(seconds) }
            case 4: rig.act { $0.reveal(for: seconds) }
            case 5: rig.act { $0.cameraCheck(for: seconds) }
            case 6: rig.act { $0.openChat(typing: on) }
            case 7: rig.act { $0.chatHeard("What's next?") }
            case 8: rig.act { $0.chatListening(on) }
            case 9: rig.act { $0.chatReplyBegan() }
            case 10: rig.act { $0.chatReply(appending: "Standup in five. ") }
            case 11: rig.act { $0.chatReplyEnded() }
            case 12: rig.act { $0.chatNotice("I didn't catch that.") }
            case 13: rig.handle(.closeChat)
            case 14: rig.act { $0.showSessions = on }
            case 15: rig.act { $0.setSpeaking(on) }
            case 16: rig.act { $0.flush() }
            default: rig.act { $0.sounds = on }
            }
        }
    }
}

/// The same throws every run, so a failure can be found again.
struct IslandDice: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func below(_ limit: Int) -> Int { Int.random(in: 0..<limit, using: &self) }
    mutating func chance(_ oneIn: Int) -> Bool { below(oneIn) == 0 }
    mutating func pick<Value>(_ values: [Value]) -> Value { values[below(values.count)] }
}
