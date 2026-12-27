import Foundation
import Testing
@testable import TishkaCore

/// "Connected" means that what Claude Code does will reach him, not that a line is in a file.
@Suite struct MenuHooksTests {
    private let folder: HookTestFolder
    private var settings: URL { folder.file("settings.json") }
    private var managed: URL { folder.file("managed.json") }
    private var socket: URL { folder.file("hook.sock") }

    init() throws { folder = try HookTestFolder() }

    private func state(_ version: String? = "2.1.358 (Claude Code)", deaf: String? = nil) -> MenuState.Hooks {
        MenuState.Hooks(settings: settings, managed: managed, socket: socket, claudeVersion: version, deaf: deaf)
    }
    private func write(_ text: String, to file: URL) throws { try Data(text.utf8).write(to: file) }

    @Test func connectedMeansThatHooksArrive() throws {
        #expect(state() == .notConnected)
        #expect(state(deaf: "Could not open the hook socket.") == .notConnected)   // first things first
        try HooksInstaller.install(file: settings, socket: socket, claudeVersion: "2.1.358")
        #expect(state() == .connected)
        #expect(state(nil) == .connected)   // not asked for its version yet: no reason to bother anybody
        #expect(state(deaf: "Could not open the hook socket.") == .silent("Could not open the hook socket."))

        try write(#"{"allowManagedHooksOnly": true}"#, to: managed)
        #expect(state() == .silent("Your organization allows only its own hooks."))
        try write(#"{"disableAllHooks": true}"#, to: managed)
        #expect(state() == .silent("All hooks are switched off in \(managed.path) (disableAllHooks)."))
        try write("{}", to: managed)
        #expect(state() == .connected)

        var mine = try JSONValue.parse(Data(contentsOf: settings))
        mine["disableAllHooks"] = true
        try write(mine.serialized(), to: settings)
        #expect(state() == .silent("All hooks are switched off in \(settings.path) (disableAllHooks)."))
    }

    /// An older Claude Code gets fewer hooks. With them it is up to date, for as long as it stays that old.
    @Test func anOlderClaudeCodeIsNotOutdatedForEver() throws {
        try HooksInstaller.install(file: settings, socket: socket, claudeVersion: "2.1.200")
        #expect(state("2.1.200 (Claude Code)") == .connected)
        #expect(state() == .outdated)
    }

    @Test func whatIsWrongWithTheFileIsSaidFirst() throws {
        try write("{ nope", to: settings)
        #expect(state() == .unreadable("Not valid JSON, line 1: \(settings.path) was left alone."))
    }
}
