import Foundation
import Testing
@testable import TishkaCore

@Suite struct KeyFileGrammarTests {
    @Test func readsNamesAndValues() {
        let found = KeyStore.parse("ANTHROPIC_API_KEY=sk-ant-1\nGEMINI_API_KEY = g-2 \n")
        #expect(found == ["ANTHROPIC_API_KEY": "sk-ant-1", "GEMINI_API_KEY": "g-2"])
    }

    @Test func splitsAtTheFirstEqualsSign() {
        #expect(KeyStore.parse("A=b=c==") == ["A": "b=c=="])
    }

    @Test func skipsCommentsBlankLinesAndLinesWithoutEquals() {
        let text = "# a comment\n   # an indented one\n\njust words\nA=1\n#B=2\n"
        #expect(KeyStore.parse(text) == ["A": "1"])
    }

    @Test func acceptsExport() {
        #expect(KeyStore.parse("export A=1\nexport\tB=2\nexported=3") == ["A": "1", "B": "2", "exported": "3"])
    }

    @Test func aBlankValueDoesNotSwallowTheNextLine() {
        // The reference's parser reads this as A="B=x".
        #expect(KeyStore.parse("A= \nB=x\n") == ["A": "", "B": "x"])
        #expect(KeyStore.parse("A=\nB=x") == ["A": "", "B": "x"])
    }

    @Test func aHashInsideAValueBelongsToIt() {
        // The reference cuts the value at any '#'.
        #expect(KeyStore.parse("A=abc#def") == ["A": "abc#def"])
        #expect(KeyStore.parse("A=abc # the work key") == ["A": "abc"])
        #expect(KeyStore.parse("A=\"abc # kept\" # dropped") == ["A": "abc # kept"])
    }

    @Test func aByteOrderMarkDoesNotSpoilTheFirstName() {
        #expect(KeyStore.parse("\u{FEFF}A=1\nB=2") == ["A": "1", "B": "2"])
    }

    @Test func readsQuotes() {
        #expect(KeyStore.parse("A='single'\nB=\"double\"\nC=`back`\nD=' kept '") == ["A": "single", "B": "double", "C": "back", "D": " kept "])
        #expect(KeyStore.parse(#"A="line\nnext \"quoted\" back\\slash""#) == ["A": "line\nnext \"quoted\" back\\slash"])
        #expect(KeyStore.parse(#"A='no\nescapes'"#) == ["A": #"no\nescapes"#])
        #expect(KeyStore.parse("A=\"never closed") == ["A": "\"never closed"])
    }

    @Test func aQuotedValueStaysOnItsLine() {
        #expect(KeyStore.parse("A=\"first\nB=second\"") == ["A": "\"first", "B": "second\""])
    }

    @Test func theLastDuplicateWins() {
        #expect(KeyStore.parse("A=1\nA=2") == ["A": "2"])
    }

    @Test func aBlankLineDoesNotHideAKeyAboveIt() {
        // The file the app makes has a blank `NAME=` for every key, and a key may be typed above it.
        #expect(KeyStore.parse("A=1\nA=\n") == ["A": "1"])
        #expect(KeyStore.parse("A=1\nA=\"  \"") == ["A": "1"])
    }

    @Test func handlesWindowsLineEnds() {
        #expect(KeyStore.parse("A=1\r\nB=2\r\n") == ["A": "1", "B": "2"])
    }

    @Test func expandsNothing() {
        #expect(KeyStore.parse("A=$HOME/${B}") == ["A": "$HOME/${B}"])
    }

    @Test func ignoresNamesThatAreNotNames() {
        #expect(KeyStore.parse("two words=1\n=2\nA-B=3\nOK_1=4") == ["OK_1": "4"])
    }
}

@Suite struct KeyStoreTests {
    let file: URL

    init() throws {
        file = try scratchDirectory().appendingPathComponent(".env")
    }

    /// The date is the same every time, as a copy keeps it: neither date nor size tells that a key has changed.
    private func write(_ text: String, to other: URL? = nil) throws {
        let file = other ?? file
        try Data(text.utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_800_000_000)], ofItemAtPath: file.path)
    }

    @Test func readsAKeyFromTheFile() throws {
        try write("# the key\nANTHROPIC_API_KEY=sk-ant-1\n")
        let store = KeyStore(file: file, environment: { [:] })
        #expect(store.value("ANTHROPIC_API_KEY") == "sk-ant-1")
        #expect(store.value("GEMINI_API_KEY") == nil)
    }

    @Test func aMissingFileHasNoKeys() {
        #expect(KeyStore(file: file, environment: { [:] }).value("ANTHROPIC_API_KEY") == nil)
        // Nor has a folder in its place.
        #expect(KeyStore(file: file.deletingLastPathComponent(), environment: { [:] }).value("ANTHROPIC_API_KEY") == nil)
    }

    @Test func aKeyAddedWhileRunningIsThereOnTheNextRead() throws {
        let store = KeyStore(file: file, environment: { [:] })
        #expect(store.value("ANTHROPIC_API_KEY") == nil)
        try write("ANTHROPIC_API_KEY=first")
        #expect(store.value("ANTHROPIC_API_KEY") == "first")
        try write("ANTHROPIC_API_KEY=other")
        #expect(store.value("ANTHROPIC_API_KEY") == "other")
    }

    @Test func aKeyRemovedWhileRunningIsGone() throws {
        try write("ANTHROPIC_API_KEY=a\nGEMINI_API_KEY=b")
        let store = KeyStore(file: file, environment: { [:] })
        #expect(store.value("GEMINI_API_KEY") == "b")
        try write("ANTHROPIC_API_KEY=a")
        #expect(store.value("GEMINI_API_KEY") == nil)
        try FileManager.default.removeItem(at: file)
        #expect(store.value("ANTHROPIC_API_KEY") == nil)
    }

    @Test func aBlankValueIsMissing() throws {
        try write("ANTHROPIC_API_KEY=\nGEMINI_API_KEY=   \nGOOGLE_API_KEY=\"\"\nLOCAL_API_KEY=\"  \"")
        let store = KeyStore(file: file, environment: { [:] })
        for name in ["ANTHROPIC_API_KEY", "GEMINI_API_KEY", "GOOGLE_API_KEY", "LOCAL_API_KEY"] {
            #expect(store.value(name) == nil, "\(name)")
        }
    }

    @Test func theEnvironmentWins() throws {
        try write("ANTHROPIC_API_KEY=from-file")
        let store = KeyStore(file: file, environment: { ["ANTHROPIC_API_KEY": " from-shell\n"] })
        #expect(store.value("ANTHROPIC_API_KEY") == "from-shell")
    }

    @Test func aBlankEnvironmentValueDoesNotHideTheFile() throws {
        // In the reference a variable that is set but empty blocks the file for the whole run.
        try write("ANTHROPIC_API_KEY=from-file")
        let store = KeyStore(file: file, environment: { ["ANTHROPIC_API_KEY": "  "] })
        #expect(store.value("ANTHROPIC_API_KEY") == "from-file")
    }

    @Test func aLinkedFileIsFollowed() throws {
        // The keys live among someone's dotfiles, with a link in their place here.
        let link = file.deletingLastPathComponent().appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: file)
        let store = KeyStore(file: link, environment: { [:] })
        try write("ANTHROPIC_API_KEY=first")
        #expect(store.value("ANTHROPIC_API_KEY") == "first")
        // Pointed at another file, and back: the keys of the work and the home.
        let home = file.deletingLastPathComponent().appendingPathComponent("home")
        try write("ANTHROPIC_API_KEY=other", to: home)
        try FileManager.default.removeItem(at: link)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: home)
        #expect(store.value("ANTHROPIC_API_KEY") == "other")
    }

    @Test func aFileThatCouldNotBeReadIsReadOnceItCan() throws {
        try write("ANTHROPIC_API_KEY=mine")
        let store = KeyStore(file: file, environment: { [:] })
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        _ = store.value("ANTHROPIC_API_KEY")   // nil, unless the tests run as root
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        #expect(store.value("ANTHROPIC_API_KEY") == "mine")
    }

    @Test func aFileTooLargeForKeysIsLeftAlone() throws {
        let store = KeyStore(file: file, environment: { [:] })
        let line = "ANTHROPIC_API_KEY=x\n#"
        try write(line + String(repeating: "x", count: (1 << 20) - line.count))
        #expect(store.value("ANTHROPIC_API_KEY") == "x")
        try write(line + String(repeating: "x", count: (1 << 20) - line.count + 1))
        #expect(store.value("ANTHROPIC_API_KEY") == nil)
    }

    @Test func showsThePathFromTheHomeFolder() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(KeyStore(file: home.appendingPathComponent(".tishka/.env"), environment: { [:] }).shownPath == "~/.tishka/.env")
        #expect(KeyStore(file: URL(fileURLWithPath: "/tmp/elsewhere/.env"), environment: { [:] }).shownPath == "/tmp/elsewhere/.env")
    }
}
