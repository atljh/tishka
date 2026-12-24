import Foundation
import Testing
@testable import TishkaCore

@Suite struct AmbientMemoryTests {
    init() { _ = AmbientTestHome.path }

    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tishka-ambient-\(UUID().uuidString)/ambient.json")
    }

    @Test func nothingRememberedWithoutAFile() {
        #expect(AmbientMemory.load(nil) == AmbientMemory())
        #expect(AmbientMemory.load(temporaryFile()) == AmbientMemory())
        AmbientMemory.update(nil) { $0.mutedMics = ["a": 0.5] }   // nil keeps nothing, and does not fail
    }

    @Test func eachOwnerKeepsItsValueWhenTheOtherWrites() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        AmbientMemory.update(file) { $0.diskWarnedDay = "2026-12-24" }
        AmbientMemory.update(file) { $0.mutedMics = ["a": 0.6] }
        let memory = AmbientMemory.load(file)
        #expect(memory.diskWarnedDay == "2026-12-24")
        #expect(memory.mutedMics == ["a": 0.6])

        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        #expect(mode?.intValue == 0o600, "readable by the user only")
    }

    @Test func aBrokenFileIsStartedOver() throws {
        let file = temporaryFile()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: file)
        #expect(AmbientMemory.load(file) == AmbientMemory())
        AmbientMemory.update(file) { $0.mutedMics = ["a": 0.3] }
        #expect(AmbientMemory.load(file).mutedMics == ["a": 0.3])
    }

    /// A version before knew less, and one before that kept a level of which it did not say whose.
    @Test func anOlderFileIsReadAsFarAsItGoes() throws {
        for text in [#"{"diskWarnedDay":"2026-12-24"}"#, #"{"diskWarnedDay":"2026-12-24","micLevel":0.42}"#, #"{"diskWarnedDay":"2026-12-24","mutedMics":{"a":0.6}}"#] {
            #expect(try JSONDecoder().decode(AmbientMemory.self, from: Data(text.utf8)).diskWarnedDay == "2026-12-24", "\(text)")
        }
    }

    @Test func theDefaultFileLivesInTishkasOwnFolder() {
        #expect(AmbientMemory.file.lastPathComponent == "ambient.json")
        #expect(AmbientMemory.file.deletingLastPathComponent().path == Paths.home.path)
    }
}
