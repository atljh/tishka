import Foundation
import Testing
@testable import TishkaCore

/// One session of Claude Code, made up, and all he has to go by: hooks that come late, a command that shows a moment gone
/// by, a mark that lags behind the work, turns broken off without a word, helpers that go on after the turn.
@MainActor private final class Walk {
    private enum Status: String { case busy, waiting, idle }
    private enum Last { case nothing, prompted, finished, asked, wantedLeave, brokenOff, helped }

    private var dice: IslandDice
    /// In the background; with his hooks; new enough to have one for Esc.
    let background: Bool, hooked: Bool, tellsEsc: Bool
    private var status: Status? = .idle, mark = "done", marked = 0, gone = false, last = Last.nothing
    private var toolRuns = false, saidDone = false

    private let rig = IslandRig(), mapper = HookMapper()
    private var tracker = ClaudeSessionTracker(home: "/Users/me"), rounds = ClaudeRounds()
    private var now: TimeInterval = 0, spoke: TimeInterval = 0
    private var plans: [(at: TimeInterval, act: () -> Void)] = []
    private var due: TimeInterval?, looking = false, short = false, listed = false

    private var stops = 0, breaks = 0, questions = 0, chimes: [Chime] = []
    private(set) var story: [String] = [], lie: String?

    init(seed: UInt64) {
        dice = IslandDice(seed: seed)
        (background, hooked, tellsEsc) = (dice.chance(2), dice.chance(2), dice.chance(2))
        story = ["background \(background), hooked \(hooked), tells of Esc \(tellsEsc)"]
    }

    // MARK: Time

    private func seconds(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &dice) }
    private func after(_ seconds: TimeInterval, _ act: @escaping () -> Void) { plans.append((now + seconds, act)) }
    private func pass(_ seconds: TimeInterval) {
        let end = now + seconds
        while let index = plans.indices.min(by: { plans[$0].at < plans[$1].at }), plans[index].at <= end {
            let plan = plans.remove(at: index)
            now = plan.at
            rig.to(now)
            plan.act()
        }
        now = end
        rig.to(now)
    }

    // MARK: What it does

    private func turn(_ status: Status?, _ last: Last, mark: String) {
        (self.status, self.last) = (status, last)
        marked += 1
        let latest = marked
        after(seconds(0...4)) { [self] in if latest == marked { self.mark = mark } }
        after(seconds(0...1)) { [self] in ring() }
    }

    private static let test = #","tool_name":"Bash","tool_input":{"command":"swift test"}"#, helper = #","agent_id":"a","agent_type":"general""#
    private func hook(_ name: String, _ more: String = "") {
        guard hooked else { return }
        spoke = max(spoke, now + seconds(0...0.8))
        let payload = #"{"hook_event_name":"\#(name)","session_id":"s","cwd":"/Users/me/api"\#(more)}"#
        after(spoke - now) { [self] in
            guard let payload = try? JSONValue.parse(Data(payload.utf8)) else { return }
            for event in mapper.events(for: payload, app: nil, term: nil) {
                if event.mood == .done { stops += 1 }
                tell(tracker.heard(event, at: rig.now), "hook")
            }
        }
    }

    /// The end of a turn, whether his hooks tell of it (and call it done) or not.
    private func over(_ more: String = "") {
        if !hooked { stops += 1 }
        hook("Stop", more)
    }

    private func step() {
        var choices: [String]
        switch status {
        case .busy: choices = ["finish", "finish", "tool", "permission", "esc", "help"] + (background ? ["ask"] : [])
        case .idle where last == .helped: choices = ["helper", "helper", "report"]
        case .waiting: choices = ["answer", "answer", "esc"]
        case .idle: choices = ["prompt", "prompt", "prompt", "leave"] + (background ? ["stop"] : [])
        case nil: choices = ["prompt", "leave"]
        }
        // Killed before any list had it: then nobody can tell, and its tile goes with those that say nothing for half an hour.
        if status != nil, listed, dice.chance(25) { choices = ["die"] }
        let act = dice.pick(choices)
        story.append("\(Int(now)) \(act)")
        if status == .busy, toolRuns { toolRuns = false; hook("PostToolUse", Self.test) }
        switch act {
        case "prompt": hook("UserPromptSubmit", #","prompt":"fix it""#); turn(.busy, .prompted, mark: "working")
        case "tool": hook("PreToolUse", Self.test); toolRuns = true
        case "permission":
            hook("PreToolUse", Self.test); hook("PermissionRequest", Self.test)
            questions += 1
            turn(.waiting, .wantedLeave, mark: "blocked")
        case "answer": toolRuns = true; turn(.busy, .prompted, mark: "working")   // and no hook until the tool has run
        case "finish": over(); turn(.idle, .finished, mark: "done")
        case "ask": questions += 1; over(); turn(.idle, .asked, mark: "blocked")
        case "help": over(#","background_tasks":[{"id":"a","type":"subagent","status":"running"}]"#); turn(.idle, .helped, mark: "working")
        case "helper": hook("PreToolUse", Self.test + Self.helper); hook("PostToolUse", Self.test + Self.helper)
        case "report": hook("SubagentStop", Self.helper); hook("UserPromptSubmit", #","prompt":"it is done""#); turn(.busy, .prompted, mark: "working")
        case "esc":
            breaks += 1
            if tellsEsc { hook("Interrupt") }
            turn(.idle, .brokenOff, mark: "done")
        case "stop": hook("SessionEnd"); status = nil
        case "leave": hook("SessionEnd"); gone = true
        default: gone = true   // killed: no hook
        }
        after(seconds(0...1)) { [self] in ring() }
    }

    // MARK: How he looks

    private func ring() {
        let due = rounds.rings(at: rig.now).timeIntervalSince(IslandRig.start)
        if !looking { look(at: due) }
    }

    private func look(at time: TimeInterval) {
        if let due, due <= time { return }
        due = time
        after(max(0, time - now)) { [self] in
            guard due == time else { return }
            due = nil
            if !looking { look() }
        }
    }

    private func look() {
        looking = true
        rounds.begins()
        let asked = rig.now
        after(seconds(0...0.5)) { [self] in
            var entry = #""sessionId":"s","cwd":"/Users/me/api","kind":"\#(background ? "background" : "interactive")""#
            if let status { entry += #","pid":7,"status":"\#(status.rawValue)""# + (status == .waiting ? #","waitingFor":"permission prompt""# : "") }
            if background { entry += #","id":"1f2e3d4c","state":"\#(mark)""# }
            let printed = Data((gone ? "[]" : "[{\(entry)}]").utf8)
            // Of helpers he knows only once their hooks have spoken, and for as long as they do.
            let rests = status != .busy && status != .waiting && (last != .helped || !(0...AgentTracker.stillBusy).contains(now - spoke))
            // A mark will do for "at work", unless a hook has called it done.
            let truth = (gone: gone, rests: rests, works: status == .busy || last == .helped || mark == "working" && !saidDone)
            after(seconds(0...1.5)) { [self] in
                for event in take(printed, asked: asked) {
                    let rests = !event.sessionEnded && (event.interrupted || event.mood == .done)
                    if event.sessionEnded && !truth.gone || rests && !truth.rests && hooked || event.mood == .working && !truth.works {
                        lie = lie ?? "at \(Int(now)) the list told of what was not so"
                    }
                }
            }
        }
    }

    private func take(_ printed: Data, asked: Date) -> [IslandEvent] {
        looking = false
        let end = { (date: Date) in self.look(at: date.timeIntervalSince(IslandRig.start)) }
        if dice.chance(20) { end(rounds.fails(at: rig.now)); return [] }
        short = !short && dice.chance(20)   // now and then the list is empty for no reason
        let list = short ? [] : ClaudeSession.list(printed) ?? []
        listed = listed || !list.isEmpty
        let news = tracker.ingest(list, at: asked)
        news.forEach { tell($0, "list") }
        end(rounds.ends(news: !news.isEmpty, busy: list.contains { $0.phase == .working || $0.phase == .waiting }, unsure: tracker.unsure, at: rig.now))
        return news
    }

    private func tell(_ event: IslandEvent, _ who: String) {
        if event.mood != nil { saidDone = event.mood == .done && who == "hook" }
        rig.take()   // among them the reminders of a question nobody answers
        rig.post(event)
        chimes += rig.take().compactMap { if case .chime(let chime) = $0 { chime } else { nil } }
        story.append("\(Int(now)) \(who): \(event.mood?.rawValue ?? (event.interrupted ? "interrupted" : event.sessionEnded ? "ended" : "-"))")
    }

    // MARK: The walk

    /// - Returns: what is wrong once it has been quiet for a while. nil: nothing.
    func wrong(steps: Int) -> String? {
        look(at: seconds(0...10))
        for _ in 0..<steps where !gone {
            step()
            pass(dice.chance(3) ? seconds(0.2...6) : seconds(6...90))
        }
        pass(500)   // what fails twice in a row is asked again after 45 s
        rig.handle(.hover(true))
        rig.pass(1)
        let kind = rig.snapshot.tiles.first?.kind
        story.append("tile \(kind.map(\.rawValue) ?? "none"), done \(chimes.filter { $0 == .done }.count) of \(stops), asked \(chimes.filter { $0 == .needsYou }.count) of \(questions)")

        let rests: Set<Tile.Kind?> = [nil, .done, .idle]
        let right: Set<Tile.Kind?> = switch (gone, last) {
        case (true, _): rests
        case (_, .prompted): [.working]
        case (_, .wantedLeave), (_, .asked): [.waiting]
        case (_, .finished): hooked ? [.done] : rests
        case (_, .brokenOff): hooked ? [.idle] : rests
        case (_, .nothing): [nil]
        case (_, .helped): background ? [.working, .done] : rests
        }
        if let lie { return lie }
        guard right.contains(kind) else { return "the tile" }
        let done = chimes.filter { $0 == .done }.count
        // Without hooks an Esc looks like the end of a turn, and a short turn may go by unseen.
        guard hooked ? done == stops : done <= stops + breaks else { return "how often it was done" }
        guard chimes.filter({ $0 == .needsYou }).count <= questions, !chimes.contains(.failed) else { return "a chime for nothing" }
        return nil
    }
}

@MainActor @Suite struct ClaudeWalkTests {
    /// Whatever the order things came in: the list never told of what was not so, once it is quiet the tile shows what the
    /// session does, and nothing was announced twice.
    @Test func whateverTheOrderTheTileIsRightInTheEnd() {
        for seed in 1...600 as ClosedRange<UInt64> {
            let walk = Walk(seed: seed)
            if let wrong = walk.wrong(steps: 25) {
                Issue.record("seed \(seed), \(wrong): \(walk.story.joined(separator: "; "))")
                return
            }
        }
    }
}
