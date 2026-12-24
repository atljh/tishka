import Foundation
import Testing
@testable import TishkaKit

/// Every file here lives in a fresh temporary folder: the real `~/.tishka` is never touched.
@Suite struct KeysFileTests {
    private func withFolder(_ body: (URL) throws -> Void) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-keys-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        try body(folder)
    }

    private func mode(_ url: URL) throws -> Int {
        try #require(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    @Test func theTemplateIsReadyToFillIn() {
        let lines = KeysFile.template.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        // A key pasted after the = must count. Lines that start commented out made pasted keys silently ignored.
        #expect(lines.filter { !$0.hasPrefix("#") && !$0.isEmpty } == ["ANTHROPIC_API_KEY=", "GEMINI_API_KEY=", "LOCAL_API_KEY="])
        #expect(lines.contains { $0.hasPrefix("# ") })       // and it says what to do
        #expect(KeysFile.template.hasSuffix("=\n"))           // the last line is a whole line
        #expect(!KeysFile.template.contains("—"))
    }

    @Test func aMissingFileIsCreatedFromTheTemplateForTheUserOnly() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent("home/.env")
            try #expect(KeysFile.ensure(at: file) == file)
            try #expect(String(contentsOf: file, encoding: .utf8) == KeysFile.template)
            try #expect(mode(file) == 0o600)
            try #expect(mode(file.deletingLastPathComponent()) == 0o700)
        }
    }

    @Test func anExistingFileKeepsItsKeys() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent(".env")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("GEMINI_API_KEY=mine\n".utf8).write(to: file)
            try KeysFile.ensure(at: file)
            try KeysFile.ensure(at: file)
            try #expect(String(contentsOf: file, encoding: .utf8) == "GEMINI_API_KEY=mine\n")
        }
    }

    @Test func anExistingFileOpenToOthersIsClosed() throws {
        try withFolder { folder in
            let file = folder.appendingPathComponent(".env")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("ANTHROPIC_API_KEY=mine\n".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
            try KeysFile.ensure(at: file)
            try #expect(mode(file) == 0o600)
            try #expect(String(contentsOf: file, encoding: .utf8) == "ANTHROPIC_API_KEY=mine\n")
        }
    }

    @Test func aFolderThatCannotBeMadeIsAnErrorNotACrash() throws {
        try withFolder { folder in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let blocker = folder.appendingPathComponent("not-a-folder")
            try Data().write(to: blocker)
            #expect(throws: (any Error).self) { try KeysFile.ensure(at: blocker.appendingPathComponent(".env")) }
        }
    }
}
