import Foundation
import Testing
@testable import TishkaCore

/// docs/DESIGN.md, "Sounds, persistence, time": the state file.
@Suite @MainActor
struct IslandStateFileTests {
    /// A directory of its own for one test, removed afterwards: once every save still queued is
    /// through, or the last of them would put the directory back.
    private func scratch(_ body: (_ directory: URL, _ file: URL) throws -> Void) throws {
        let directory = try IslandTestHome.scratch()
        defer {
            Island.StateFile.queue.sync {}
            try? FileManager.default.removeItem(at: directory)
        }
        try body(directory, directory.appendingPathComponent("state.json"))
    }

    /// The ids in the file, once everything queued for it has been written.
    private func ids(in file: URL) throws -> [String] {
        Island.StateFile.queue.sync {}
        let root = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        return (root?["sessions"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String }
    }

    private func record(_ id: String, last: Double = IslandRig.start.timeIntervalSince1970, unseen: Bool = true) -> String {
        "{\"id\":\"\(id)\",\"project\":\"\(id)\",\"state\":\"done\",\"turnSince\":\(last),\"last\":\(last),\"unseen\":\(unseen)}"
    }

    private func file(_ records: [String]) -> Data {
        Data("{\"version\":1,\"sessions\":[\(records.joined(separator: ","))]}".utf8)
    }

    @Test func tilesSurviveARestart() throws {
        try scratch { directory, file in
            let first = IslandRig(stateFile: file)
            first.post(.session("api", .working, "editing main.swift", title: "Fix login", newTurn: true))
            first.post(.session("web", .done, badge: .set(Badge(kind: .pr, text: "PR #42 ready", url: "https://github.com/acme/web/pull/42"))))
            first.post(.session("ask", .needsYou, "needs your OK: git push --force"))
            first.post(.hands(.working, "Opening Mail"))
            first.to(3)
            try #expect(ids(in: file) == ["api", "web", "ask"])

            let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
            #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
            try #expect(FileManager.default.contentsOfDirectory(atPath: directory.path) == ["state.json"], "no temporary file is left")
            let text = try String(contentsOf: file, encoding: .utf8)
            #expect(!text.contains("editing"), "what a session is doing is not kept")
            #expect(!text.contains("git push"), "nor what it asked")
            #expect(!text.contains("waiting"), "a session that waits is saved as done")

            let second = IslandRig(stateFile: file, after: 60)
            second.handle(.hover(true))
            #expect(second.snapshot.tiles == [
                Tile(id: "web", kind: .pr, mark: .icon(.pullRequest), tint: .done, title: "web", status: "PR #42 ready"),
                Tile(id: "api", kind: .working, mark: .dot(hue: 335), tint: .working, title: "Fix login", subtitle: "api", status: "Working · 1m"),
                Tile(id: "ask", kind: .done, mark: .dot(hue: Island.Text.hue("ask")), tint: .done, title: "ask", status: "Done"),
            ])
            #expect(second.snapshot.question == nil, "a question does not survive a restart: its session is kept as done")
            #expect(second.snapshot.waitingCount == 0)
            #expect(second.snapshot.mood == .working, "api may well still be at it; his own hands are not")
            #expect(second.island.recentActivity(within: 3600).map(\.at) == [IslandRig.start, IslandRig.start, IslandRig.start])
            #expect(second.take() == [], "nothing chimes for what was loaded")
        }
    }

    @Test func itSavesAtMostEveryTwoSecondsAndOnceMoreAfterTheLastChange() throws {
        try scratch { _, file in
            let rig = IslandRig(stateFile: file)
            rig.post(.session("a", .working))
            try #expect(ids(in: file) == ["a"], "the first change is written at once")
            rig.to(0.5)
            rig.post(.session("b", .working))
            rig.to(1)
            rig.post(.session("c", .working))
            rig.to(1.9)
            try #expect(ids(in: file) == ["a"], "two seconds have not passed")
            rig.to(2.1)
            try #expect(ids(in: file) == ["a", "b", "c"])
            #expect(rig.ticks == 1, "one tick, asked for by the island itself")

            rig.to(100)
            rig.post(.session("a", .working, "a different line"))
            try #expect(ids(in: file) == ["b", "c", "a"], "long enough since the last save: at once again")
        }
    }

    @Test func aSessionAtWorkCostsOneWriteAMinute() throws {
        try scratch { _, file in
            let rig = IslandRig(stateFile: file)
            var writes = 0
            var written = Data()
            for step in 0..<60 {
                rig.to(Double(step) * 5)
                rig.post(.session("api", .working, "editing file \(step).swift"))
                Island.StateFile.queue.sync {}
                let now = try Data(contentsOf: file)
                if now != written { writes += 1 }
                written = now
            }
            #expect(writes == 5, "sixty events in five minutes")
            #expect(rig.ticks == 0, "and no tick was needed for them")
        }
    }

    @Test func whatHasExpiredIsNotBroughtBack() throws {
        try scratch { _, file in
            let first = IslandRig(stateFile: file)
            first.post(.session("seen", .done))
            first.post(.session("news", .done))
            first.handle(.openTile("seen"))
            first.to(3)
            try #expect(ids(in: file) == ["seen", "news"])

            let second = IslandRig(stateFile: file, after: 700)
            #expect(second.snapshot.dots.map(\.id) == ["news"], "seen and done for more than ten minutes")
            try #expect(ids(in: file) == ["news"], "and the file is brought up to date")
        }
    }

    @Test func aDismissedTileIsNotKept() throws {
        try scratch { _, file in
            let rig = IslandRig(stateFile: file)
            rig.post(.session("api", .working))
            rig.post(.session("web", .working))
            rig.handle(.dismissTile("api"))
            rig.to(3)
            try #expect(ids(in: file) == ["web"])
        }
    }

    @Test(arguments: ["", "not json at all", "{\"hello\":1}", "{\"version\":2,\"sessions\":[]}", "[1,2,3]",
                      "{\"version\":1,\"sessions\":[{\"id\":7}]}", "{\"version\":1,\"sessions\":[{\"id\":\"a\",\"state\":\"flying\",\"turnSince\":1,\"last\":1,\"unseen\":true}]}"])
    func aFileThatIsNotOursIsNoSessions(content: String) throws {
        try scratch { _, file in
            try Data(content.utf8).write(to: file)
            let rig = IslandRig(stateFile: file)
            #expect(rig.snapshot.dots.isEmpty)
            #expect(rig.snapshot.summary == "All quiet")
            rig.post(.session("api", .working))
            try #expect(ids(in: file) == ["api"], "and the island goes on from there")
        }
    }

    @Test func aMissingAnUnreadableOrAHugeFileIsNoSessions() throws {
        try scratch { directory, file in
            #expect(IslandRig(stateFile: file).snapshot.dots.isEmpty, "missing")
            #expect(IslandRig(stateFile: directory).snapshot.dots.isEmpty, "a directory")

            var huge = self.file([record("api")])
            huge.append(Data(repeating: 0x20, count: Island.StateFile.maxBytes))
            try huge.write(to: file)
            #expect(IslandRig(stateFile: file).snapshot.dots.isEmpty, "valid, but far too large to be ours")
        }
    }

    @Test func whatTheFileSaysIsCheckedLikeAnythingFromOutside() throws {
        try scratch { _, file in
            let long = String(repeating: "x", count: 10_000)
            let now = IslandRig.start.timeIntervalSince1970
            try self.file([
                record("ok"),
                record("ok"),
                record(""),
                record("ambient"),
                record(String(repeating: "i", count: 300)),
                record("future", last: 1e300, unseen: false),
                record("ancient", last: -1e300),
                "{\"id\":\"hands\",\"project\":\"Mail\",\"state\":\"done\",\"turnSince\":\(now),\"last\":\(now),\"unseen\":true}",
                "{\"id\":\"big\",\"project\":\"\(long)\",\"title\":\"\(long)\",\"state\":\"waiting\",\"turnSince\":\(now),\"last\":\(now),\"unseen\":true,"
                    + "\"badge\":{\"kind\":\"pr\",\"text\":\"\(long)\",\"url\":\"javascript:alert(1)\"}}",
            ]).write(to: file)

            let rig = IslandRig(stateFile: file, after: 60)
            rig.handle(.hover(true))
            #expect(rig.snapshot.tiles.map(\.id).sorted() == ["big", "future", "ok"], "no session twice, and no hands from a file")
            let big = rig.snapshot.tiles.first { $0.id == "big" }
            #expect(big?.kind == .pr, "a waiting session comes back as done, with its badge")
            #expect(big?.title.count == 60)
            #expect(big?.subtitle?.count == 60)
            #expect(big?.status.count == 80)
            #expect(rig.snapshot.dots.map(\.id).sorted() == ["big", "ok"])

            rig.to(700)
            #expect(Set(rig.snapshot.tiles.map(\.id)) == ["ok", "big"], "a record dated in the future counts from now, not for ever")
            rig.take()
            rig.handle(.openTile("big"))
            #expect(rig.take() == [.focusSession("big", app: nil)], "a link that is not a web link is not kept")
        }
    }

    @Test func onlyTheLastSixteenAreTaken() throws {
        try scratch { _, file in
            try self.file((1...40).map { record(String(format: "s%02d", $0)) }).write(to: file)
            let rig = IslandRig(stateFile: file, after: 60)
            #expect(rig.island.recentActivity(within: 3600, limit: 100).compactMap(\.project).sorted() == (25...40).map { String(format: "s%02d", $0) })
        }
    }

    @Test func aFileThatCannotBeWrittenDoesNotStopTheIsland() throws {
        try scratch { directory, _ in
            let blocker = directory.appendingPathComponent("not-a-directory")
            try Data().write(to: blocker)
            let rig = IslandRig(stateFile: blocker.appendingPathComponent("state.json"))
            rig.post(.session("api", .working))
            rig.to(10)
            rig.post(.session("api", .done))
            Island.StateFile.queue.sync {}
            Log.flush()
            #expect(rig.snapshot.dots.map(\.state) == [.done])
            #expect(rig.take() == [.chime(.done)])
        }
    }
}
