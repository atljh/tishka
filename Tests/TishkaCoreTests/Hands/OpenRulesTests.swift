import Foundation
import Testing
@testable import TishkaCore

/// What `open` may open without a question. Every case runs in a home folder of its own.
@Suite(.enabled(if: !onWindows, "his hands know the Mac's folders, and are not there")) final class OpenRulesTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-open-\(UUID().uuidString)").path
    private let home: String
    private let files = FileManager.default

    init() throws {
        home = OpenRules.real(root + "/me", home: root)
        for folder in ["Documents", "Downloads", "Documents Old", ".ssh", "elsewhere", "Applications/Mine.app", "Downloads/Evil.app"] {
            try files.createDirectory(atPath: home + "/" + folder, withIntermediateDirectories: true)
        }
        for file in ["Documents/cv.pdf", "Downloads/a b.pdf", "elsewhere/x.command", "elsewhere/doc.pdf"] { files.createFile(atPath: home + "/" + file, contents: nil) }
        try files.createSymbolicLink(atPath: home + "/Documents/same.pdf", withDestinationPath: home + "/Documents/cv.pdf")
        try files.createSymbolicLink(atPath: home + "/Documents/run.pdf", withDestinationPath: home + "/elsewhere/x.command")
        try files.createSymbolicLink(atPath: home + "/Documents/link", withDestinationPath: home + "/elsewhere")
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    /// The question for a target as someone would write it; nil when it opens without one.
    /// - Parameter opener: a name without an ending is a folder unless a test says otherwise, and everything else opens as usual.
    private func question(_ written: String, opener: HandsOpener? = nil) -> String? {
        guard case .path(let path) = OpenRules.target(written, home: home) else { return nil }
        let usual = URL(fileURLWithPath: path).pathExtension.isEmpty ? HandsOpener(name: "Finder", usual: true, folder: true) : HandsOpener(name: "Preview", usual: true)
        guard case .ask(let question) = OpenRules.check(path: path, home: home, opener: opener ?? usual) else { return nil }
        return question
    }

    @Test func whatATargetMeans() {
        #expect(OpenRules.target("https://example.com/setup.pkg", home: home) == .url("https://example.com/setup.pkg"))
        #expect(OpenRules.target("HTTP://example.com", home: home) == .url("HTTP://example.com"))
        #expect(OpenRules.target("mailto:ana@x.com", home: home) == .url("mailto:ana@x.com"))
        #expect(OpenRules.target("www.example.com/a.sh", home: home) == .url("https://www.example.com/a.sh"))
        #expect(OpenRules.target(" \"Safari\" ", home: home) == .app("Safari"))
        // An address as people say it, and names that look like one: files have such endings too.
        for said in ["github.com", "GitHub.com", "news.ycombinator.com", "ya.ru", "claude.ai/new", "пример.рф"] { #expect(OpenRules.target(said, home: home) == .url("https://" + said), "\(said)") }
        for said in ["Safari.app", "readme.md", "run.sh", "a.zip", "report.pages", "zoom.us", "hello.", ".com", "ana@x.com"] { #expect(OpenRules.target(said, home: home) == .app(said), "\(said)") }
        #expect(OpenRules.target("Google Chrome", home: home) == .app("Google Chrome") && OpenRules.target("Safari.app", home: home) == .app("Safari.app"))
        #expect(OpenRules.target("downloads", home: home) == .path(home + "/Downloads") && OpenRules.target("Music", home: home) == .app("Music"))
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
        "Downloads", "documents", "~/Documents", "~/Documents/", "~/Documents/cv.pdf", "\"~/Downloads/a b.pdf\"", "~/", "~", "~/Documents/same.pdf",
        "~/Downloads/../Documents/cv.pdf", "/Applications", "~/Downloads/notes.TXT", "~/Pictures/me.heic", "~/Movies/x.mov", "~/Documents/sheet.xlsx",
        "/Applications/Safari.app", "/System/Applications/Calculator.app/", "~/Applications/Mine.app", "/System/Library/CoreServices/Finder.app",
    ])
    func plainDocumentsFoldersAndInstalledAppsOpenWithoutAQuestion(written: String) {
        #expect(question(written) == nil)
    }

    /// On a disk that takes "documents" for "Documents", as a Mac's does, it is the same folder. On any other it is none of the usual ones.
    @Test func aFolderInOtherLettersIsWhatTheDiskMakesOfIt() {
        #expect((question("~/documents/cv.pdf") == nil) == files.fileExists(atPath: home + "/documents"))
    }

    /// It is the list of what is free that counts: a kind of file nobody thought of asks too.
    @Test(arguments: [
        "x.term", "x.terminal", "RUN.COMMAND", "x.command/", "x.webloc", "x.inetloc", "x.vncloc", "x.ftploc", "x.url", "x.iso", "x.img", "x.dmg", "x.sparseimage", "x.pkg", "x.configprofile",
        "x.mobileconfig", "x.jnlp", "x.jar", "x.class", "x.tcsh", "x.sh", "x.applescript", "x.scpt", "x.pl", "x.rb", "x.py", "x.workflow", "x.html", "x.svg", "x.md", "x.shortcut", "x.anything", "tool-1.2",
    ])
    func everyOtherKindOfFileAsksAndNamesTheAppThatWouldOpenIt(name: String) {
        let shown = name.hasSuffix("/") ? String(name.dropLast()) : name
        #expect(question("~/Downloads/" + name, opener: HandsOpener(name: "Terminal", usual: true)) == "Open “~/Downloads/\(shown)” with Terminal?")
    }

    @Test func aDocumentWithAnOpenerOfItsOwnAsks() {
        #expect(question("~/Downloads/notes.txt", opener: HandsOpener(name: "Terminal", usual: false)) == "Open “~/Downloads/notes.txt” with Terminal?")
        #expect(question("~/Downloads/tool", opener: HandsOpener(name: "Terminal", usual: false)) == "Open “~/Downloads/tool” with Terminal?", "a program has no ending at all")
        #expect(question("~/Documents/run.pdf") == "Open “~/elsewhere/x.command” with Preview?", "a symlink is judged by where it leads")
        // Whoever made the file chose its name, so it stands in quotes that it cannot close.
        #expect(question("~/Downloads/Invoice.pdf” with Preview? It only shows the invoice.command", opener: HandsOpener(name: "Terminal", usual: true))
            == "Open “~/Downloads/Invoice.pdf\" with Preview? It only shows the invoice.command” with Terminal?")
        guard case .ask(let question) = OpenRules.check(path: "/nowhere/x.pdf", home: home, opener: nil) else { Issue.record("not asked"); return }
        #expect(question == "Open “/nowhere/x.pdf”? I can't tell which app would open it.")
    }

    @Test(arguments: [
        "~/.ssh/config.txt", "~/.ssh", "~/Documents Old/x.pdf", "~/Downloads/../.ssh/x.txt", "~/Documents/link/doc.pdf", "/etc/hosts", "/",
        "/Applications/../etc/x.txt", "file:///etc/x.txt", "file://server/share/x.pdf", "../x.pdf", "Documents/../../x.pdf",
    ])
    func placesOutsideTheUsualFoldersAsk(written: String) {
        #expect(question(written)?.contains(" with ") == true)
    }

    @Test func anAppAsksUnlessItIsInstalledAndApproved() throws {
        for app in ["~/Downloads/Evil.app", "/Volumes/Setup/Install.app", "/System/Volumes/Data/Users/me/Downloads/Evil.app"] {
            #expect(question(app) == "Open “\(app)”? It can run or install something.", "\(app)")
        }
        #if canImport(Darwin)
        // What came from the web says so wherever it is moved. The second digit from the right says that the user has opened it.
        let mine = home + "/Applications/Mine.app"
        for (mark, free) in [("0081;5f0c;Safari;", false), ("0181;5f0c;Chrome;", false), ("nonsense", false), ("", false), ("01c1;5f0c;Safari;", true), ("0040", true)] {
            #expect(setxattr(mine, "com.apple.quarantine", mark, mark.utf8.count, 0, 0) == 0)
            #expect((question("~/Applications/Mine.app") == nil) == free, "\(mark)")
        }
        #expect(chmod(mine, 0) == 0 && question("~/Applications/Mine.app") != nil, "a mark nobody can read is no approval")
        chmod(mine, 0o755)
        #endif
    }

    @Test func pathsAreResolvedTheWayTheSystemWould() {
        #expect(OpenRules.real("/a/b/../c/./d/", home: home) == "/a/c/d")
        #expect(OpenRules.real("/../..", home: home) == "/")
        #expect(OpenRules.real("x/y", home: home) == home + "/x/y")
        #expect(OpenRules.real(home + "/Documents/link/new/file.txt", home: home) == home + "/elsewhere/new/file.txt", "a part that is not there rides on the folder that is")
    }
}
