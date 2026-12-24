import Foundation
import Testing
@testable import TishkaCore

/// What `open` may open without a question. Every case runs in a home folder of its own.
@Suite final class OpenRulesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-open-\(UUID().uuidString)").path
    private let home: String
    private let files = FileManager.default

    private static let can = "It can run or install something."
    private static let outside = "It's outside your usual folders."

    init() throws {
        home = OpenRules.real(root + "/me", home: root)
        for folder in ["Documents", "Downloads", "Documents Old", ".ssh", "elsewhere"] {
            try files.createDirectory(atPath: home + "/" + folder, withIntermediateDirectories: true)
        }
        write("Documents/cv.pdf", "%PDF-1.7")
        write("Downloads/a b.pdf", "%PDF-1.7")
        write("Downloads/usb.pdf", "%PDF-1.7", executable: true)
        write("Downloads/run.command", "echo hi")
        write("Downloads/tool", "plain text", executable: true)
        write("Downloads/tool-1.2", "plain text", executable: true)
        write("Downloads/a.out", Data([0xCF, 0xFA, 0xED, 0xFE, 7, 0, 0, 1]), executable: true)
        write("Downloads/run.txt", "#!/bin/sh\nrm -rf ~", executable: true)
        write("Downloads/script.txt", "#!/bin/sh\necho not marked as a program")
        write("Downloads/Shortcut", Data("book".utf8) + Data([0, 0, 0, 0]) + Data("mark".utf8) + Data([0, 0, 0, 0]))
        write("Downloads/empty.txt", "")
        write(".ssh/config", "Host *")
        write("Documents Old/x.pdf", "%PDF-1.7")
        write("elsewhere/x.command", "echo hi")
        write("elsewhere/doc.pdf", "%PDF-1.7")
        try files.createDirectory(atPath: home + "/Downloads/Evil.app/Contents", withIntermediateDirectories: true)
        try files.createSymbolicLink(atPath: home + "/Documents/same.pdf", withDestinationPath: home + "/Documents/cv.pdf")
        try files.createSymbolicLink(atPath: home + "/Documents/run", withDestinationPath: home + "/elsewhere/x.command")
        try files.createSymbolicLink(atPath: home + "/Documents/link", withDestinationPath: home + "/elsewhere")
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    private func write(_ path: String, _ text: String, executable: Bool = false) { write(path, Data(text.utf8), executable: executable) }
    private func write(_ path: String, _ data: Data, executable: Bool = false) {
        files.createFile(atPath: home + "/" + path, contents: data, attributes: [.posixPermissions: executable ? 0o755 : 0o644])
    }

    /// The question's second sentence for a target as someone would write it; nil when it opens without one.
    private func why(_ written: String) -> String? {
        guard case .path(let path) = OpenRules.target(written, home: home) else { return nil }
        guard case .ask(let question) = OpenRules.check(path: path, home: home) else { return nil }
        return question.range(of: "? ").map { String(question[$0.upperBound...]) }
    }

    @Test func whatATargetMeans() {
        #expect(OpenRules.target("https://example.com/setup.pkg", home: home) == .url("https://example.com/setup.pkg"))
        #expect(OpenRules.target("HTTP://example.com", home: home) == .url("HTTP://example.com"))
        #expect(OpenRules.target("mailto:ana@x.com", home: home) == .url("mailto:ana@x.com"))
        #expect(OpenRules.target("www.example.com/a.sh", home: home) == .url("https://www.example.com/a.sh"))
        #expect(OpenRules.target(" \"Safari\" ", home: home) == .app("Safari"))
        #expect(OpenRules.target("Google Chrome", home: home) == .app("Google Chrome") && OpenRules.target("Safari.app", home: home) == .app("Safari.app"))
        #expect(OpenRules.target("downloads", home: home) == .path(home + "/Downloads"))
        #expect(OpenRules.target("Рабочий стол", home: home) == .path(home + "/Desktop"))
        #expect(OpenRules.target("~", home: home) == .path(home) && OpenRules.target("~/", home: home) == .path(home))
        #expect(OpenRules.target("~/Documents/same.pdf", home: home) == .path(home + "/Documents/cv.pdf"), "a symlink is followed to where it leads")
        #expect(OpenRules.target("'~/Downloads/a b.pdf'", home: home) == .path(home + "/Downloads/a b.pdf"))
        #expect(OpenRules.target("file://" + home + "/Downloads/a%20b.pdf", home: home) == .path(home + "/Downloads/a b.pdf"))
        // Other schemes are not links: an odd path with a slash, an app nobody has without one.
        #expect(OpenRules.target("javascript:alert(1)", home: home) == .app("javascript:alert(1)"))
        #expect(OpenRules.target("x-apple.systempreferences://a/b", home: home) == .path(home + "/x-apple.systempreferences:/a/b"))
        #expect(OpenRules.target("file://server/share/x.pdf", home: home) == .path("file://server/share/x.pdf"))
    }

    @Test(arguments: [
        "Downloads", "documents", "~/Documents", "~/Documents/", "~/documents/cv.pdf", "\"~/Downloads/a b.pdf\"", "~/Downloads/usb.pdf",
        "~/Downloads/not-there.pdf", "~/", "~", "~/Documents/same.pdf", "~/Downloads/../Documents/cv.pdf", "/Applications",
        "/Applications/Safari.app", "/System/Applications/Calculator.app/", "~/Downloads/empty.txt", "~/Downloads/script.txt",
        "~/Applications/Mine.app", "/System/Library/CoreServices/Finder.app",
    ])
    func ordinaryThingsOpenWithoutAQuestion(written: String) {
        #expect(why(written) == nil)
    }

    @Test(arguments: [
        "~/Downloads/run.command", "~/Downloads/RUN.COMMAND", "~/Downloads/run.command/", "~/Downloads/Evil.app", "~/Downloads/missing.PKG",
        "~/Downloads/x.dmg", "~/Downloads/x.webloc", "~/Downloads/x.url", "~/Documents/x.sh", "~/Downloads/tool", "~/Downloads/tool-1.2", "~/Documents/run", "~/Documents/link/x.command",
        "/tmp/x.terminal", "FILE:///tmp/a%2Esh", "~/Downloads/a.out", "~/Downloads/run.txt", "/System/Volumes/Data/Users/me/Downloads/Evil.app",
        "~/Documents/setup.mobileconfig", "~/Downloads/x.jar", "~/Downloads/Thing.workflow",
    ])
    func programsAsk(written: String) {
        #expect(why(written) == Self.can)
    }

    @Test(arguments: [
        "~/.ssh/config", "~/Documents Old/x.pdf", "~/Downloads/../.ssh/config", "~/Documents/link/doc.pdf", "/etc/hosts", "/",
        "/Applications/../etc/hosts", "file:///etc/hosts", "file://server/share/x.pdf", "../x.pdf", "Documents/../../x",
    ])
    func placesOutsideTheUsualFoldersAsk(written: String) {
        #expect(why(written) == Self.outside)
    }

    @Test func aFileURLOfAProgramAsksAndOfADocumentDoesNot() {
        #expect(why("file://" + home + "/Downloads/run.command") == Self.can)
        #expect(why("file://" + home + "/Downloads/a%20b.pdf") == nil)
    }

    @Test func anAliasAsksBecauseItCanLeadAnywhere() {
        #expect(why("~/Downloads/Shortcut") == "It's an alias, so it can open something else.")
    }

    @Test func whatCannotBeReadAsks() throws {
        write("Downloads/locked.pdf", "%PDF-1.7")
        try files.setAttributes([.posixPermissions: 0o000], ofItemAtPath: home + "/Downloads/locked.pdf")
        defer { try? files.setAttributes([.posixPermissions: 0o644], ofItemAtPath: home + "/Downloads/locked.pdf") }
        // As root (some CI containers) every file can be read, and then there is nothing to ask about.
        guard FileHandle(forReadingAtPath: home + "/Downloads/locked.pdf") == nil else { return }
        #expect(why("~/Downloads/locked.pdf") == "I can't read it to check what it is.")
    }

    #if canImport(Darwin)
    /// A file with a size and nothing on disk is how one that is still in iCloud looks.
    @Test func aFileThatIsNotDownloadedYetIsNotReadAndAsks() throws {
        files.createFile(atPath: home + "/Documents/cloud.pdf", contents: nil)
        let handle = try #require(FileHandle(forWritingAtPath: home + "/Documents/cloud.pdf"))
        try handle.truncate(atOffset: 1 << 20)
        try handle.close()
        #expect(why("~/Documents/cloud.pdf") == "I can't read it to check what it is.")
    }
    #endif

    @Test func theQuestionNamesWhatWouldReallyOpen() {
        func question(_ written: String) -> String? {
            guard case .path(let path) = OpenRules.target(written, home: home),
                  case .ask(let question) = OpenRules.check(path: path, home: home) else { return nil }
            return question
        }
        #expect(question("~/Documents/run") == "Open ~/elsewhere/x.command? It can run or install something.", "where the symlink leads")
        #expect(question("~/.ssh/config") == "Open ~/.ssh/config? It's outside your usual folders.")
        #expect(question(home + "/Documents Old/x.pdf") == "Open ~/Documents Old/x.pdf? It's outside your usual folders.")
        #expect(question("/nowhere/at all/x.sh") == "Open /nowhere/at all/x.sh? It can run or install something.")
    }

    @Test func pathsAreResolvedTheWayTheSystemWould() {
        #expect(OpenRules.real("/a/b/../c/./d/", home: home) == "/a/c/d")
        #expect(OpenRules.real("/../..", home: home) == "/")
        #expect(OpenRules.real("x/y", home: home) == home + "/x/y")
        #expect(OpenRules.real(home + "/Documents/link/new/file.txt", home: home) == home + "/elsewhere/new/file.txt", "a part that is not there rides on the folder that is")
    }
}
