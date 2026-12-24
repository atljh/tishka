import Foundation
import Testing
@testable import TishkaCore

/// What the installer does to the file itself: links, modes, backups, files it must not read, changes made meanwhile.
extension HooksInstallerTests {
    @Test func aSymlinkIsFollowedNotReplaced() throws {
        let real = folder.file("dotfiles/claude-settings.json")
        try FileManager.default.createDirectory(at: real.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\n  \"model\": \"opus\"\n}\n".utf8).write(to: real)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: "../dotfiles/claude-settings.json")

        guard case .changed(let backup?) = try install() else { Issue.record("no backup"); return }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == "../dotfiles/claude-settings.json")
        #expect(try text(real).contains("#tishka"))
        #expect(backup.deletingLastPathComponent().path == file.deletingLastPathComponent().path)       // next to the name the user knows
        #expect(try text(backup) == "{\n  \"model\": \"opus\"\n}\n")
        #expect(folder.names(in: "dotfiles") == ["claude-settings.json"])
        #expect(status() == .installed)

        try HooksInstaller.uninstall(file: file)
        #expect(try text(real) == "{\n  \"model\": \"opus\"\n}\n")
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == "../dotfiles/claude-settings.json")
    }

    @Test func linksThatLeadNowhere() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        // A link whose file does not exist yet: the file is made where the link points.
        try FileManager.default.createSymbolicLink(atPath: file.path, withDestinationPath: folder.file("later/settings.json").path)
        #expect(status() == .noFile)
        #expect(try install() == .changed(backup: nil))
        #expect(try text(folder.file("later/settings.json")) == Self.fresh(HooksInstaller.events))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == folder.file("later/settings.json").path)

        // Links in a circle: said, not followed for ever.
        let one = folder.file("claude/one.json"), two = folder.file("claude/two.json")
        try FileManager.default.createSymbolicLink(atPath: one.path, withDestinationPath: "two.json")
        try FileManager.default.createSymbolicLink(atPath: two.path, withDestinationPath: "one.json")
        #expect(throws: HooksInstaller.Failure.self) { try HooksInstaller.install(file: one, socket: Self.socket) }
        guard case .unreadable = HooksInstaller.status(file: one, socket: Self.socket).state else { Issue.record("a circle of links was read"); return }
    }

    @Test(arguments: ["{ \"hooks\": ", "{\"hooks\": {}} trailing", "{'hooks': {}}", "\u{0}", "{\"a\": 1,}", "// comment\n{}"])
    func invalidJSONIsLeftAlone(_ broken: String) throws {
        try write(broken)
        #expect(throws: HooksInstaller.Failure.self) { try install() }
        #expect(throws: HooksInstaller.Failure.self) { try HooksInstaller.uninstall(file: file) }
        guard case .unreadable(let message) = status() else { Issue.record("read as settings"); return }
        #expect(message.contains(file.path) && message.contains("JSON"))
        #expect(try text() == broken)
        #expect(folder.names(in: "claude") == ["settings.json"])
    }

    @Test(arguments: ["[]", "\"settings\"", "5", "null", "{\"hooks\": []}", "{\"hooks\": \"x\"}", "{\"hooks\": null}",
                      "{\"hooks\": {\"PreToolUse\": {}}}", "{\"hooks\": {\"Stop\": \"x\"}}", "{\"hooks\": {\"SessionEnd\": null}}"])
    func unexpectedShapesAreLeftAlone(_ odd: String) throws {
        try write(odd)
        do {
            try install()
            Issue.record("installed into \(odd)")
        } catch let failure as HooksInstaller.Failure {
            guard case .unexpectedShape(let path, _) = failure else { Issue.record("\(failure)"); return }
            #expect(path == file.path)
        }
        guard case .unreadable = status() else { Issue.record("read as settings"); return }
        // Nothing of ours can be in there, so there is nothing to remove; only a file that is not settings at all is refused.
        if odd.hasPrefix("{") {
            #expect(try HooksInstaller.uninstall(file: file) == .unchanged)
        } else {
            #expect(throws: HooksInstaller.Failure.self) { try HooksInstaller.uninstall(file: file) }
        }
        #expect(try text() == odd)
        #expect(folder.names(in: "claude") == ["settings.json"])
    }

    /// A key written twice means its last value to Claude Code. Which one the person meant nobody can tell, and an
    /// uninstall that empties one must not bring the other to life: refused, both ways.
    @Test(arguments: ["{\"hooks\": {\"Stop\": [1]}, \"model\": \"x\", \"hooks\": {\"Stop\": [{\"hooks\": [{\"command\": \"x #tishka\"}]}]}}",
                      "{\"hooks\": {\"Stop\": [1], \"PreToolUse\": [], \"Stop\": [{\"hooks\": [{\"command\": \"x #tishka\"}]}]}}"])
    func aKeyWrittenTwiceIsRefused(_ doubled: String) throws {
        try write(doubled)
        #expect(throws: HooksInstaller.Failure.self) { try install() }
        #expect(throws: HooksInstaller.Failure.self) { try HooksInstaller.uninstall(file: file) }
        guard case .unreadable(let message) = status() else { Issue.record("read as settings"); return }
        #expect(message.contains("twice"))
        #expect(try text() == doubled)
        #expect(folder.names(in: "claude") == ["settings.json"])
    }

    /// Entries we cannot read are not ours: they stay as they are, and ours go in beside them.
    @Test func oddEntriesAreSteppedAround() throws {
        let odd = "{\n  \"hooks\": {\n    \"PreToolUse\": [\n      5,\n      \"x\",\n      null,\n      {\n        \"hooks\": \"nope\"\n      },\n      {\n        \"matcher\": \"Bash\"\n      },\n      {\n        \"hooks\": [\n          7,\n          {\n            \"command\": 9\n          }\n        ]\n      }\n    ],\n    \"Elicitation\": 12\n  }\n}\n"
        try write(odd)
        #expect(status() == .notInstalled)
        try install()
        let after = try settings()
        #expect(after["hooks"]?["PreToolUse"]?.array?.count == 7)
        #expect(after["hooks"]?["Elicitation"] == 12)
        #expect(status() == .installed)
        try HooksInstaller.uninstall(file: file)
        #expect(try text() == odd)
    }

    @Test func whatIsNotAFileIsNotRead() throws {
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
        #expect(throws: HooksInstaller.Failure.self) { try install() }
        guard case .unreadable = status() else { Issue.record("a folder was read"); return }
        try FileManager.default.removeItem(at: file)

        try Data(count: ClaudeSettingsFile.sizeLimit + 1).write(to: file)
        #expect(throws: HooksInstaller.Failure.self) { try install() }
        #expect(throws: HooksInstaller.Failure.self) { try HooksInstaller.uninstall(file: file) }
        #expect(leftovers.isEmpty)
    }

    /// "I may not look" is not "there is nothing": what we take for no file we write over without a backup. (The superuser may always look.)
    @Test(.enabled(if: NSUserName() != "root")) func aFileWeMayNotLookAtIsNotAMissingOne() throws {
        try write("{\"model\": \"opus\"}")
        let home = file.deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home)
        let state = status(), refused = #expect(throws: HooksInstaller.Failure.self) { try install() }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: home)
        guard case .unreadable = state, case .unreadable? = refused else { Issue.record("\(state), \(String(describing: refused))"); return }
        #expect(try text() == "{\"model\": \"opus\"}")
    }

    @Test(arguments: [0o600, 0o644, 0o640, 0o444])
    func theModeStays(_ mode: Int) throws {
        try write("{}\n", mode: mode)
        guard case .changed(let backup?) = try install() else { Issue.record("no backup"); return }
        #expect(HookTestFolder.mode(file) == mode)
        #expect(HookTestFolder.mode(backup) == mode)
        try HooksInstaller.uninstall(file: file)
        #expect(HookTestFolder.mode(file) == mode)
        #expect(try text() == "{}\n")
    }

    @Test func onlyTheLastThreeBackupsStay() throws {
        try write("{\n  \"round\": 0\n}\n")
        try Data("theirs".utf8).write(to: folder.file("claude/settings.json.bak-2025-01-01"))
        try Data("theirs".utf8).write(to: folder.file("claude/settings.json.tishka-backup"))
        var kept: [String] = []
        for round in 1...6 {
            let before = try text()
            guard case .changed(let backup?) = try install(socket: URL(fileURLWithPath: "/round/\(round)/hook.sock")) else { Issue.record("no backup"); return }
            #expect(try text(backup) == before)
            kept.append(backup.lastPathComponent)
            #expect(backups == Array(kept.suffix(3)).sorted())
        }
        #expect(kept == kept.sorted(), "newer backups must sort after older ones")
        #expect(folder.names(in: "claude").contains("settings.json.bak-2025-01-01") && folder.names(in: "claude").contains("settings.json.tishka-backup"))
        #expect(leftovers.isEmpty)
    }

    #if canImport(Darwin)
    /// A locked file (Finder's "Locked") can be read and cannot be replaced: the write fails at its very last step.
    @Test func aWriteThatFailsLeavesNothingBehind() throws {
        try write("{\n  \"round\": 0\n}\n")
        for round in 1...3 { try install(socket: URL(fileURLWithPath: "/round/\(round)/hook.sock")) }
        let before = try text(), kept = backups
        #expect(kept.count == 3)
        try FileManager.default.setAttributes([.immutable: true], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.immutable: false], ofItemAtPath: file.path) }

        #expect { try install() } throws: { error in
            guard case HooksInstaller.Failure.unwritable(let named, _)? = error as? HooksInstaller.Failure else { return false }
            return named == file.path
        }
        #expect { try HooksInstaller.uninstall(file: file) } throws: { $0 is HooksInstaller.Failure }
        #expect(try text() == before)
        #expect(backups == kept, "no backup of a change that did not happen, and none of the older ones pruned for it")
        #expect(leftovers.isEmpty)
    }
    #endif

    @Test func backupsAreNamedAfterTheTime() throws {
        try write("one\n")
        let when = Date(timeIntervalSince1970: 1_798_107_330.123)          // 2026-12-24 10:15:30.123 UTC
        for expected in ["settings.json.tishka-backup-20261224T101530123Z", "settings.json.tishka-backup-20261224T101530123Z-1"] {
            let outcome = try ClaudeSettingsFile.rewrite(file, now: when) { data in Data((String(decoding: data ?? Data(), as: UTF8.self) + "more\n").utf8) }
            #expect(outcome == .changed(backup: folder.file("claude/" + expected)))
        }
        #expect(try text() == "one\nmore\nmore\n")
        #expect(try text(folder.file("claude/settings.json.tishka-backup-20261224T101530123Z")) == "one\n")
    }

    /// Claude Code writes this file too. A change of its own made while we were deciding is not undone.
    @Test func aChangeMadeMeanwhileIsNotLost() throws {
        try write("first\n")
        var calls = 0
        let outcome = try ClaudeSettingsFile.rewrite(file) { data in
            calls += 1
            if calls == 1 { try Data("second\n".utf8).write(to: file) }                 // someone else, in the middle of our turn
            return Data((String(decoding: data ?? Data(), as: UTF8.self) + "ours\n").utf8)
        }
        #expect(calls == 2)
        #expect(try text() == "second\nours\n")
        guard case .changed(let backup?) = outcome else { Issue.record("no backup"); return }
        #expect(try text(backup) == "second\n")

        // It never holds still: we give up and leave it as the other side made it.
        var turn = 0
        #expect(throws: HooksInstaller.Failure.changing(file: file.path)) {
            try ClaudeSettingsFile.rewrite(file) { _ in
                turn += 1
                try Data("turn \(turn)\n".utf8).write(to: file)
                return Data("ours\n".utf8)
            }
        }
        #expect(try text() == "turn 2\n")
        #expect(leftovers.isEmpty)
    }

    /// Copying takes its time. A change made while the backup is being written is seen as well, and that backup, of what the
    /// file no longer held when we changed it, does not stay behind.
    @Test func aChangeMadeDuringTheBackupIsNotLost() throws {
        try write("first\n")
        var backedUp = 0
        /// The moment a backup gets its name.
        func now() -> Date {
            backedUp += 1
            if backedUp == 1 { try? Data("second\n".utf8).write(to: file) }
            return Date(timeIntervalSince1970: 1_798_107_330 + Double(backedUp))
        }
        let outcome = try ClaudeSettingsFile.rewrite(file, now: now()) { Data((String(decoding: $0 ?? Data(), as: UTF8.self) + "ours\n").utf8) }
        #expect(try text() == "second\nours\n")
        guard case .changed(let backup?) = outcome else { Issue.record("no backup"); return }
        #expect(try text(backup) == "second\n")
        #expect(backups == [backup.lastPathComponent])
        #expect(leftovers.isEmpty)
    }

    @Test func statusSaysWhenHooksAreSwitchedOff() throws {
        try write("{\"disableAllHooks\": true, \"allowManagedHooksOnly\": true}")
        #expect(HooksInstaller.status(file: file, socket: Self.socket) == .init(state: .notInstalled, disableAllHooks: true, allowManagedHooksOnly: true))
        try install()
        #expect(HooksInstaller.status(file: file, socket: Self.socket, claudeVersion: Self.current)
            == .init(state: .installed, events: HooksInstaller.events, disableAllHooks: true, allowManagedHooksOnly: true))
        #expect(HooksInstaller.status(file: file, socket: Self.socket).events == HooksInstaller.events)      // whatever the version
        try write("{\"disableAllHooks\": false, \"allowManagedHooksOnly\": \"yes\"}")
        #expect(HooksInstaller.status(file: file, socket: Self.socket) == .init(state: .notInstalled))
    }
}
