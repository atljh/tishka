#if os(macOS)
import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

@MainActor @Suite(.serialized, .timeLimit(.minutes(5))) struct ClaudeWatchTests {
    /// A folder like the one Claude Code keeps, a list that can be changed, and what the island was told.
    @MainActor private final class Stage {
        let folder: URL, tiles: URL
        let settings: SettingsStore
        let answers = Answers()
        var told: [IslandEvent] = []
        lazy var watch = ClaudeWatch(settings: settings, folder: folder, tiles: tiles, list: { [answers] in answers.next() }) { [unowned self] in told.append($0) }

        init() throws {
            let home = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-watch-\(UUID().uuidString)")
            folder = home.appendingPathComponent("sessions")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("one".utf8).write(to: folder.appendingPathComponent("1.json"))
            tiles = home.appendingPathComponent("state.json")
            settings = SettingsStore(file: home.appendingPathComponent("settings.json"))
        }
        deinit { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

        func wait(_ condition: () -> Bool) async throws {
            for _ in 0..<1_000 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
            try #require(condition())
        }
    }

    private final class Answers: @unchecked Sendable {
        private let lock = NSLock()
        private var list: [ClaudeSession]? = [], count = 0
        var asked: Int { lock.withLock { count } }
        func set(_ list: [ClaudeSession]?) { lock.withLock { self.list = list } }
        func next() -> [ClaudeSession]? { lock.withLock { count += 1; return list } }
    }

    private func session(_ phase: ClaudeSession.Phase) -> ClaudeSession { ClaudeSession(id: "s", job: "1f2e3d4c", name: "fix the login", cwd: "/a/api", phase: phase) }

    @Test func theBellRingsWhenAFileIsWrittenInPlace() async throws {
        let stage = try Stage()
        var rings = 0
        let bell = FolderBell(stage.folder, latency: 0.05) { rings += 1 }
        #expect(bell != nil && FolderBell(stage.folder.appendingPathComponent("nowhere")) {} == nil)
        try await Task.sleep(for: .milliseconds(300))   // what was written before it began to listen may still ring
        let before = rings
        let file = try FileHandle(forWritingTo: stage.folder.appendingPathComponent("1.json"))
        try file.write(contentsOf: Data("two".utf8))
        try file.close()
        try await stage.wait { rings > before }
    }

    /// Whoever cleans up `~/.claude` by hand takes the folder with it, and Claude Code makes a new one.
    @Test func theBellOutlivesItsFolderButNotItsOwner() async throws {
        let stage = try Stage()
        var rings = 0
        var bell = FolderBell(stage.folder, latency: 0.05) { rings += 1 }
        try await Task.sleep(for: .milliseconds(300))
        try FileManager.default.removeItem(at: stage.folder)
        try FileManager.default.createDirectory(at: stage.folder, withIntermediateDirectories: false)
        try await Task.sleep(for: .milliseconds(300))
        let before = rings
        try Data("two".utf8).write(to: stage.folder.appendingPathComponent("2.json"))
        try await stage.wait { rings > before }

        try Data("three".utf8).write(to: stage.folder.appendingPathComponent("3.json"))
        #expect(bell != nil)
        bell = nil   // with a ring on its way
        let last = rings
        try await Task.sleep(for: .milliseconds(500))
        #expect(rings == last)
    }

    @Test func itFollowsTheListAndTheSwitch() async throws {
        let stage = try Stage()
        stage.answers.set([session(.working)])
        stage.watch.start()
        try await stage.wait { stage.told.count == 1 }
        #expect(stage.told[0].name == "fix the login" && stage.told[0].project == "api" && stage.told[0].mood == .working)
        stage.answers.set([session(.waiting)])
        try Data("two".utf8).write(to: stage.folder.appendingPathComponent("1.json"))   // the bell
        try await stage.wait { stage.told.count == 2 }
        #expect(stage.told[1].mood == .needsYou)
        stage.settings.update { $0.sessions = false }
        try await stage.wait { stage.told.last?.sessionEnded == true }
        let asked = stage.answers.asked
        try Data("three".utf8).write(to: stage.folder.appendingPathComponent("1.json"))
        try await Task.sleep(for: .seconds(1.5))
        #expect(stage.answers.asked == asked, "switched off, nobody asks")
    }

    /// The island lets hooks go by while coding sessions are switched off. So what they said then is not known there.
    @Test func whatHooksSayWhileSwitchedOffIsNotTakenForTold() async throws {
        let stage = try Stage()
        stage.settings.update { $0.sessions = false }
        stage.watch.start()
        let working = IslandEvent(session: "s", mood: .working, project: "sub")
        #expect(stage.watch.heard(working) == working)
        stage.answers.set([session(.working)])
        stage.settings.update { $0.sessions = true }
        try await stage.wait { !stage.told.isEmpty }
        #expect(stage.told.map(\.mood) == [.working])
        #expect(stage.watch.heard(working).project == "api", "and from here on he listens")
    }

    /// The island remembers it at work from before he was closed.
    @Test func whoeverIsInNoListHasLeft() async throws {
        let stage = try Stage()
        let tile = #"{"id":"left","agent":"Claude Code","state":"working","turnSince":1800000000,"last":1800000000,"unseen":false}"#
        try Data(#"{"version":1,"sessions":[\#(tile)]}"#.utf8).write(to: stage.tiles)
        stage.watch.start()
        try await stage.wait { !stage.told.isEmpty }
        #expect(stage.told == [IslandEvent(session: "left", sessionEnded: true)] && stage.answers.asked == 2)
    }

    @Test func aStormOfBellsIsAnsweredOnce() async throws {
        let stage = try Stage()
        stage.watch.start()
        try await stage.wait { stage.answers.asked == 1 }
        for n in 0..<30 {
            try Data("\(n)".utf8).write(to: stage.folder.appendingPathComponent("1.json"))
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(stage.answers.asked <= 2)
    }

    @Test func whatIsNotInTheListIsNotOpened() async throws {
        let stage = try Stage()
        #expect(await stage.watch.open("s") == false)
    }
}

@Suite(.timeLimit(.minutes(1))) struct TerminalTabTests {
    /// His tab without a terminal round it: the script as he writes it, with a `claude` that notes what it is asked to show, and stays.
    private final class Tab: Sendable {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-tab-\(UUID().uuidString)")
        let shell = Process()
        init(_ job: String, link: String = "warp://session/88a1b2c3", called name: String = TerminalTab.scriptName) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let claude = folder.appendingPathComponent("it's claude/claude")
            try FileManager.default.createDirectory(at: claude.deletingLastPathComponent(), withIntermediateDirectories: true)
            // `claude attach x` is then bash with the script `attach`: a process that is called `claude`, as the real one is.
            try FileManager.default.createSymbolicLink(at: claude, withDestinationURL: URL(fileURLWithPath: "/bin/bash"))
            try Data("echo \"$1\" >> shown\nwhile [ ! -e quit ]; do sleep 0.05; done\n".utf8).write(to: folder.appendingPathComponent("attach"))
            let script = folder.appendingPathComponent(name)
            try Data(TerminalTab.script(job, claude: claude.path, folder: folder).utf8).write(to: script)
            shell.executableURL = URL(fileURLWithPath: "/bin/sh")
            shell.arguments = [script.path]
            shell.currentDirectoryURL = folder
            shell.environment = ["PATH": "/usr/bin:/bin", "WARP_FOCUS_URL": link]
            shell.standardError = FileHandle.nullDevice
            shell.standardOutput = FileHandle.nullDevice
            try shell.run()
        }
        deinit {
            FileManager.default.createFile(atPath: folder.appendingPathComponent("quit").path, contents: nil)
            shell.waitUntilExit()
            try? FileManager.default.removeItem(at: folder)
        }
        var shown: [String] { ((try? String(contentsOf: folder.appendingPathComponent("shown"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        func wait(for jobs: [String]) async throws {
            for _ in 0..<500 where shown != jobs { try await Task.sleep(for: .milliseconds(20)) }
            #expect(shown == jobs)
        }
        func turn(to job: String) async -> String? { await offMain { [folder] in TerminalTab.turn(to: job, in: folder)?.absoluteString } }
    }

    @Test func oneTabShowsOneSessionAfterTheOther() async throws {
        let tab = try Tab("a1")
        try await tab.wait(for: ["a1"])
        #expect(await tab.turn(to: "b2") == "warp://session/88a1b2c3")
        try await tab.wait(for: ["a1", "b2"])
        #expect(await tab.turn(to: "b2") == "warp://session/88a1b2c3")   // it is there already
        #expect(await tab.turn(to: "a1") != nil)
        try await tab.wait(for: ["a1", "b2", "a1"])
        #expect(tab.shell.isRunning)
    }

    @Test func theTabEndsWithWhatItShows() async throws {
        let tab = try Tab("a1")
        try await tab.wait(for: ["a1"])
        FileManager.default.createFile(atPath: tab.folder.appendingPathComponent("quit").path, contents: nil)
        await offMain { tab.shell.waitUntilExit() }
        #expect(await tab.turn(to: "b2") == nil, "nobody is there: a new tab")
        #expect(try FileManager.default.contentsOfDirectory(atPath: tab.folder.path).filter { $0.hasPrefix("tab") } == [])
    }

    @Test(arguments: ["", "warp://session/", "warp://action/new_tab", "https://session/88a1", "warp://session/88a1?command=ls", "warp://session/../action"])
    func aTabThatCannotBeShownIsLeftAlone(link: String) async throws {
        let tab = try Tab("a1", link: link)
        try await tab.wait(for: ["a1"])
        #expect(await tab.turn(to: "b2") == nil)
        #expect(tab.shown == ["a1"])
    }

    @Test func aProcessThatIsNotHisTabIsLeftAlone() async throws {
        let tab = try Tab("a1", called: "somebody-elses.command")   // the number of a tab that is gone, given to another process
        try await tab.wait(for: ["a1"])
        #expect(await tab.turn(to: "b2") == nil)
        #expect(tab.shown == ["a1"])
    }

    /// In the real terminal: `TISHKA_TEST_TAB=<id>,<id> TISHKA_HOME=<folder>`, with two background sessions that may be looked at.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_TEST_TAB"] != nil && ProcessInfo.processInfo.environment["TISHKA_HOME"] != nil))
    @MainActor func realTab() async throws {
        let jobs = try #require(ProcessInfo.processInfo.environment["TISHKA_TEST_TAB"]).split(separator: ",").map(String.init)
        let claude = try #require(ClaudeCode.executable).path
        var tabs: [String] = []
        for job in [jobs[0], jobs[1], jobs[0]] {
            #expect(await TerminalTab.show(job, claude: claude))
            try await Task.sleep(for: .seconds(4))
            tabs.append(try String(contentsOf: Paths.home.appendingPathComponent("tab"), encoding: .utf8))
        }
        #expect(Set(tabs).count == 1, "one tab for all of them")
    }

    @Test func whoIsClaude() {
        #expect(TerminalTab.isClaude(["claude", "agents"]) && TerminalTab.isClaude(["/Users/me/.local/bin/claude"]))
        #expect(!TerminalTab.isClaude(["vim", "claude"]) && !TerminalTab.isClaude(["claude-monitor"]) && !TerminalTab.isClaude([]))
    }
}
#endif
