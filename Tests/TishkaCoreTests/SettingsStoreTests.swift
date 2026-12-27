import Foundation
import Testing
@testable import TishkaCore

/// `~/.tishka/settings.json` is the user's: he changes in it what was clicked, and nothing else.
@Suite @MainActor struct SettingsStoreTests {
    private let folder: HookTestFolder
    private var file: URL { folder.file("home/settings.json") }

    init() throws { folder = try HookTestFolder() }

    private func text(_ url: URL? = nil) throws -> String { try String(contentsOf: url ?? file, encoding: .utf8) }
    private func write(_ text: String, to url: URL? = nil) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url ?? file)
    }

    @Test func aClickWritesOneKey() throws {
        let store = SettingsStore(file: file)
        #expect(!store.isBroken)
        store.update { $0.form = "gaze" }
        // The defaults are not in it: a later version's shall count for whoever has never touched them.
        #expect(try JSONValue.parse(try text()) == ["form": "gaze"])
        #expect(HookTestFolder.has(file, mode: 0o600))
        store.update { $0.form = "gaze" }
        store.update { $0.meetings = true }
        #expect(SettingsStore(file: file).value == store.value)
    }

    @Test func aKeyOfTheWrongTypeCostsOnlyItself() throws {
        try write(#"{"form": "gaze", "sounds": "yes", "language": "ru", "unknown": [1]}"#)
        let read = SettingsStore(file: file).value
        #expect(read.form == "gaze" && read.language == "ru" && read.sounds == Settings().sounds)
    }

    @Test func whatTheUserWroteStaysAsItWasWritten() throws {
        try write("{\n    \"form\": \"wave\",\n    \"fromLater\": [1, 2]\n}\n")
        let store = SettingsStore(file: file)
        // Edited by hand while he runs: a click on something else must not undo it.
        try write("{\n    \"form\": \"wave\",\n    \"localURL\": \"http://localhost:1234/v1/\",\n    \"fromLater\": [1, 2]\n}\n")
        store.update { $0.form = "pulse" }
        #expect(try text() == "{\n    \"form\": \"pulse\",\n    \"localURL\": \"http://localhost:1234/v1/\",\n    \"fromLater\": [1, 2]\n}\n")
        #expect(SettingsStore(file: file).value.localURL == "http://localhost:1234/v1/")
    }

    @Test func aLinkStaysALink() throws {
        let real = folder.file("dotfiles.json")
        try write("{\"form\": \"wave\"}", to: real)
        try FileManager.default.createSymbolicLink(at: file, withDestinationURL: real)
        SettingsStore(file: file).update { $0.form = "gaze" }
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.path) == real.path)
        #expect(try text(real) == "{\"form\": \"gaze\"}")
    }

    /// One comma short, or one too many: Foundation reads the second, but nothing could be written into it.
    @Test(arguments: ["{\n  \"form\": \"wave\"\n  \"accent\": \"pink\"\n}\n", "{\n  \"form\": \"wave\",\n}\n"])
    func aFileThatIsNotJSONIsSaidAndKept(mine: String) throws {
        try write(mine)
        let store = SettingsStore(file: file)
        #expect(store.isBroken && store.value == Settings())
        #expect(try text() == mine)
        store.update { $0.form = "gaze" }
        #expect(try text(file.appendingPathExtension("broken")) == mine)
        #expect(try JSONValue.parse(try text()) == ["form": "gaze"])
        // And only once: what is there now is right.
        store.update { $0.form = "pulse" }
        #expect(try text(file.appendingPathExtension("broken")) == mine)
        #expect(!SettingsStore(file: file).isBroken)
        // An empty file is no mistake.
        try write("")
        #expect(!SettingsStore(file: file).isBroken)
    }
}
