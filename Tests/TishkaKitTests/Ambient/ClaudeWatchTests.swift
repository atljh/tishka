#if os(macOS)
import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

@MainActor @Suite(.serialized, .timeLimit(.minutes(1))) struct ClaudeWatchTests {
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

@Suite struct TerminalTabTests {
    @Test func theScriptRunsExactlyThatCommand() throws {
        let script = TerminalTab.script(["/usr/bin/printf", "%s|", "it's", "$(id)", "a b", "; ls"])
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-script-\(UUID().uuidString).command")
        defer { try? FileManager.default.removeItem(at: file) }
        try Data(script.replacingOccurrences(of: "clear\n", with: "").utf8).write(to: file)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [file.path]
        process.standardOutput = pipe
        try process.run()
        #expect(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self) == "it's|$(id)|a b|; ls|")
        process.waitUntilExit()
    }

    private let attach = ["/Users/me/.local/bin/claude", "attach", "1f2e3d4c"]
    private let one = "warp://session/88a1b2c3d4e5f60718293a4b5c6d7e8f", two = "warp://session/0a1b2c3d4e5f60718293a4b5c6d7e8f9"
    private func tab(_ open: (argv: [String], link: String?)...) -> String? { TerminalTab.tab(running: attach, among: open)?.absoluteString }

    @Test func aSessionIsGoneBackToWhereItIsOpenElseToTheListOfAgents() {
        #expect(tab((attach, one)) == one)
        #expect(tab((["claude", "attach", "1f2e3d4c"], one)) == one, "typed by hand")
        #expect(tab((["claude", "agents"], one)) == one)
        #expect(tab((["claude", "agents"], one), (attach, two)) == two, "its own tab goes first")
        #expect(tab((["claude", "agents"], nil), (["claude", "agents", "--model", "opus"], two)) == two)
    }

    @Test func whatDoesNotShowThatSessionIsNoPlaceToGoTo() {
        for other in [["claude", "attach", "b70b6b97"], ["claude"], ["vim", "attach", "1f2e3d4c"], ["vim", "agents"], [],
                      ["claude", "agents", "--json"], ["claude", "agents", "--cwd", "/a"], ["claude", "agents", "--cwd=/a"]] {
            #expect(tab((other, one)) == nil, "\(other)")
        }
        for wrong in [nil, "", "warp://session/", "warp://action/new_tab", "https://session/88a1", "warp://session/88a1?command=ls", "warp://session/../action"] {
            #expect(tab((attach, wrong)) == nil, "\(wrong ?? "nil")")
        }
    }

    @Test func whoIsClaude() {
        #expect(TerminalTab.isClaude(["claude", "agents"]) && TerminalTab.isClaude(["/Users/me/.local/bin/claude"]))
        #expect(!TerminalTab.isClaude(["vim", "claude"]) && !TerminalTab.isClaude(["claude-monitor"]) && !TerminalTab.isClaude([]))
    }
}
#endif
