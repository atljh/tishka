import Foundation
import Testing
@testable import TishkaCore

/// A scan loop on a fake Mac: processes that burn a chosen share of one core between scans.
private struct Scans {
    var tracker = AgentTracker(home: "/Users/me")
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var cpu: [Int32: TimeInterval] = [:]
    var apps: [Int32: String] = [:]

    /// One scan, `seconds` after the last, in which each process used `percent` of a core.
    mutating func scan(_ processes: [(pid: Int32, agent: String, cwd: String, percent: Double)], after seconds: TimeInterval = 5) -> [IslandEvent] {
        now += seconds
        let found = processes.map { process -> AgentProcess in
            cpu[process.pid, default: 0] += process.percent / 100 * seconds
            return AgentProcess(pid: process.pid, agent: process.agent, cwd: process.cwd, cpuTime: cpu[process.pid]!)
        }
        return tracker.ingest(found, at: now) { apps[$0] }
    }
}

@Suite struct AgentTrackerTests {
    private let api = "/Users/me/work/api"
    private var apiSession: String { SessionID.agent("Codex", key: AgentTracker.key(api)) }

    private func working(_ session: String, agent: String = "Codex", project: String = "api", app: String? = nil, newTurn: Bool) -> IslandEvent {
        IslandEvent(session: session, mood: .working, agent: agent, project: project, app: app, newTurn: newTurn)
    }
    private func resting(_ session: String, agent: String = "Codex", project: String = "api") -> IslandEvent {
        IslandEvent(session: session, agent: agent, project: project, interrupted: true)
    }

    @Test func aBusyAgentIsWorkingAtItsSecondSighting() {
        var scans = Scans()
        #expect(scans.scan([(101, "Codex", api, 40)]).isEmpty, "first sighting: no rate to judge it by yet")
        #expect(scans.scan([(101, "Codex", api, 40)]) == [working(apiSession, newTurn: true)])
        #expect(scans.scan([(101, "Codex", api, 40)]).isEmpty, "only changes are reported")
    }

    @Test func aQuietAgentIsReportedAtRestAtOnce() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 0)])
        #expect(scans.scan([(101, "Codex", api, 0.5)]) == [resting(apiSession)], "already running, doing nothing: the island shows it once it works")
        #expect(scans.scan([(101, "Codex", api, 0.5)]).isEmpty)
    }

    @Test func aCommandThatExitsAtOnceNeverBecomesATile() {
        var scans = Scans()
        #expect(scans.scan([(101, "Codex", api, 90)]).isEmpty)   // `codex --version`
        #expect(scans.scan([]).isEmpty)
    }

    @Test func workingAtOnceButAtRestOnlyAfterThreeQuietScans() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 30)])
        _ = scans.scan([(101, "Codex", api, 30)])
        #expect(scans.scan([(101, "Codex", api, 0)]).isEmpty)
        #expect(scans.scan([(101, "Codex", api, 1.9)]).isEmpty)
        #expect(scans.scan([(101, "Codex", api, 0)]) == [resting(apiSession)], "the third quiet scan in a row")

        #expect(scans.scan([(101, "Codex", api, 2.1)]) == [working(apiSession, newTurn: true)], "above 2% of a core: working again at once")
    }

    /// The island remembers them, and two were quit while he was closed: one at work, and one that had finished, which nobody has seen.
    @Test @MainActor func whoeverLeftWhileHeWasClosed() {
        let web = SessionID.agent("Codex", key: "web"), over = SessionID.agent("Codex", key: "over")
        let file = stateFile(atWork: [apiSession: "Codex", web: "Codex", over: "Codex", "s": HookMapper.agent], done: [over])
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rig = IslandRig(stateFile: file, after: 60)
        var scans = Scans(tracker: AgentTracker(home: "/Users/me", tiles: file))
        let news = scans.scan([(101, "Codex", api, 40)])
        #expect(news == [web, over].map { IslandEvent(session: $0, sessionEnded: true) }, "he did not see how, so there is nothing to announce")
        news.forEach(rig.post)
        rig.handle(.hover(true))
        #expect(Set(rig.island.sessions.tiles.map(\.id)) == [apiSession, over, "s"])
        #expect(scans.scan([(101, "Codex", api, 40)]) == [working(apiSession, newTurn: true)])
    }

    @Test func aPauseShorterThanThreeScansIsNotRest() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 30)])
        _ = scans.scan([(101, "Codex", api, 30)])
        for _ in 1...4 {
            #expect(scans.scan([(101, "Codex", api, 0)]).isEmpty)
            #expect(scans.scan([(101, "Codex", api, 0)]).isEmpty)
            #expect(scans.scan([(101, "Codex", api, 12)]).isEmpty, "waited on the network, went on: still the same turn")
        }
    }

    @Test func exactlyTwoPercentIsNotWorking() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 2)])
        #expect(scans.scan([(101, "Codex", api, 2)]) == [resting(apiSession)])
    }

    @Test func aSessionThatKeepsWorkingSaysSoEveryThreeMinutes() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 50)])
        _ = scans.scan([(101, "Codex", api, 50)])
        var repeats: [IslandEvent] = []
        for _ in 1...72 { repeats += scans.scan([(101, "Codex", api, 50)]) }   // six more minutes
        #expect(repeats == [working(apiSession, newTurn: false)], "once in six minutes, and not as a new turn")
    }

    @Test func oneSessionPerAgentAndFolderHoweverManyProcesses() {
        var scans = Scans()
        // npm's node launcher and the native binary it starts, each under the line, together above it.
        let pair: [(pid: Int32, agent: String, cwd: String, percent: Double)] = [(101, "Codex", api, 1.2), (102, "Codex", api, 1.2)]
        _ = scans.scan(pair)
        #expect(scans.scan(pair) == [working(apiSession, newTurn: true)])

        // One of the two exits: the session stays.
        #expect(scans.scan([(102, "Codex", api, 30)]).isEmpty)
    }

    @Test func differentFoldersAndDifferentAgentsAreDifferentSessions() {
        var scans = Scans()
        let web = "/Users/me/work/web"
        let all: [(pid: Int32, agent: String, cwd: String, percent: Double)] = [
            (101, "Codex", api, 30), (102, "Codex", web, 30), (103, "OpenCode", api, 30),
        ]
        _ = scans.scan(all)
        let events = scans.scan(all)
        #expect(events.count == 3)
        #expect(Set(events.compactMap(\.session)).count == 3)
        #expect(Set(events.compactMap(\.project)) == ["api", "web"])
        #expect(Set(events.compactMap(\.agent)) == ["Codex", "OpenCode"])
    }

    @Test func theRootFolderIsIgnored() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", "/", 50), (102, "Codex", "", 50)])
        #expect(scans.scan([(101, "Codex", "/", 50), (102, "Codex", "", 50)]).isEmpty)
    }

    @Test func anAgentThatExitsWhileWorkingFinishedAndOneAtRestJustLeaves() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 50)])
        _ = scans.scan([(101, "Codex", api, 50)])
        #expect(scans.scan([]) == [
            IslandEvent(session: apiSession, mood: .done, agent: "Codex", project: "api"),
            IslandEvent(session: apiSession, sessionEnded: true),
        ], "`codex exec` ran its task and exited: that is a finish")

        _ = scans.scan([(201, "Codex", api, 0)])
        _ = scans.scan([(201, "Codex", api, 0)])
        #expect(scans.scan([]) == [IslandEvent(session: apiSession, sessionEnded: true)], "closed while idle: nothing to tell")
        #expect(scans.scan([]).isEmpty, "and it is forgotten")
    }

    @Test func aLaterStartInTheSameFolderBeginsAnew() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 50)])
        _ = scans.scan([(101, "Codex", api, 50)])
        _ = scans.scan([])
        _ = scans.scan([(301, "Codex", api, 50)])
        #expect(scans.scan([(301, "Codex", api, 50)]) == [working(apiSession, newTurn: true)])
    }

    @Test func aProcessThatVanishesAffectsOnlyItsOwnSession() {
        var scans = Scans()
        let web = "/Users/me/work/web"
        _ = scans.scan([(101, "Codex", api, 50), (102, "OpenCode", web, 50)])
        _ = scans.scan([(101, "Codex", api, 50), (102, "OpenCode", web, 50)])
        let events = scans.scan([(102, "OpenCode", web, 50)])      // 101 exited between scans
        #expect(events.allSatisfy { $0.session == apiSession })
        #expect(events.last?.sessionEnded == true)
    }

    @Test func aReusedProcessNumberWithLessCPUTimeIsNotNegativeWork() {
        var tracker = AgentTracker(home: "/Users/me")
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        _ = tracker.ingest([AgentProcess(pid: 7, agent: "Codex", cwd: api, cpuTime: 500)], at: start)
        let events = tracker.ingest([AgentProcess(pid: 7, agent: "Codex", cwd: api, cpuTime: 0.1)], at: start + 5)
        #expect(events == [resting(apiSession)])
    }

    @Test func switchingTheScanOffEndsEverySessionItReported() {
        var scans = Scans()
        _ = scans.scan([(101, "Codex", api, 50)])
        _ = scans.scan([(101, "Codex", api, 50)])
        #expect(scans.tracker.endAll() == [IslandEvent(session: apiSession, sessionEnded: true)])
        #expect(scans.tracker.endAll().isEmpty)
        #expect(scans.scan([(101, "Codex", api, 50)]).isEmpty, "switched on again, it starts from nothing")
    }

    // MARK: What is shown and stored

    @Test func theSessionIdIsStableAndHoldsNoPath() {
        let id = SessionID.agent("Codex", key: AgentTracker.key(api))
        #expect(id == "agent:Codex:" + AgentTracker.key(api))
        #expect(SessionID.isAgent(id))
        #expect(AgentTracker.key(api) == AgentTracker.key(api))
        // FNV-1a, folded to 32 bits; the expected values were computed outside this code.
        #expect(AgentTracker.key(api) == "20186a8f", "the same on every launch and every machine")
        #expect(AgentTracker.key("") == "4fd0bfc1")
        #expect(AgentTracker.key("a") == "296230c0")
        #expect(AgentTracker.key(api) != AgentTracker.key(api + "2"))
        for part in ["Users", "me", "work", "api", "/"] { #expect(!id.dropFirst("agent:Codex:".count).contains(part)) }
    }

    @Test func theProjectIsTheFoldersNameAndTheHomeFolderIsATilde() {
        #expect(AgentTracker.project("/Users/me/work/api", home: "/Users/me") == "api")
        #expect(AgentTracker.project("/Users/me/work/api/", home: "/Users/me") == "api")
        #expect(AgentTracker.project("/Users/me", home: "/Users/me") == "~")
        #expect(AgentTracker.project("/Users/me/", home: "/Users/me") == "~")
        #expect(AgentTracker.project("/Users/me/My Project", home: "/Users/me") == "My Project")
        #expect(AgentTracker.project("/tmp", home: "/Users/me") == "tmp")
        #expect(AgentTracker.project("/", home: "/Users/me") == "/")
    }

    @Test func eventsCarryTheAppTheAgentRunsInAskedOncePerSession() {
        var scans = Scans()
        scans.apps[101] = "com.mitchellh.ghostty"
        var asked = 0
        let first = [AgentProcess(pid: 101, agent: "Codex", cwd: api, cpuTime: 0)]
        let second = [AgentProcess(pid: 101, agent: "Codex", cwd: api, cpuTime: 4)]
        let third = [AgentProcess(pid: 101, agent: "Codex", cwd: api, cpuTime: 8)]
        let app: (Int32) -> String? = { pid in asked += 1; return pid == 101 ? "com.mitchellh.ghostty" : nil }
        _ = scans.tracker.ingest(first, at: scans.now, app: app)
        let events = scans.tracker.ingest(second, at: scans.now + 5, app: app)
        _ = scans.tracker.ingest(third, at: scans.now + 10, app: app)
        #expect(events == [working(apiSession, app: "com.mitchellh.ghostty", newTurn: true)])
        #expect(asked == 1)
    }

    @Test func noEventEverCarriesTextOrATitle() {
        var scans = Scans()
        var events: [IslandEvent] = []
        for percent in [50.0, 50, 0, 0, 0, 50] { events += scans.scan([(101, "Codex", api, percent)]) }
        events += scans.scan([])
        #expect(!events.isEmpty)
        #expect(events.allSatisfy { $0.text == nil && $0.title == nil && $0.meta == nil }, "nothing beside the notch, and nothing read from the agent")
    }
}

@Test func aFolderOnWindowsIsNamedLikeAnyOther() {
    let home = "C:\\Users\\Фёдор"
    #expect(AgentTracker.project("C:\\Users\\Фёдор\\src\\api", home: home) == "api")
    #expect(AgentTracker.project("C:\\Users\\Фёдор\\src\\api\\.claude\\worktrees\\fix-login", home: home) == "api")
    #expect(AgentTracker.project("C:\\Users\\Фёдор", home: "C:/Users/Фёдор") == "~")
    #expect(HookMapper.project("D:\\work\\tishka\\", home: home) == "tishka")
}
