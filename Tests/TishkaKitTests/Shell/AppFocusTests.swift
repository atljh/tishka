import Testing
@testable import TishkaKit

/// Only the deciding is tested: which app a session's hints point at. Nothing is ever brought forward here.
@MainActor @Suite struct AppFocusTests {
    @Test(arguments: [
        ("Apple_Terminal", "com.apple.Terminal"),
        ("iTerm.app", "com.googlecode.iterm2"),
        ("vscode", "com.microsoft.VSCode"),
        ("WarpTerminal", "dev.warp.Warp-Stable"),
        ("ghostty", "com.mitchellh.ghostty"),
        ("WezTerm", "com.github.wez.wezterm"),
        ("kitty", "net.kovidgoyal.kitty"),
        ("Hyper", "co.zeit.hyper"),
        ("zed", "dev.zed.Zed"),
        ("cursor", "com.todesktop.230313mzl4w4u92"),
    ])
    func aTerminalIsKnownByWhatItCallsItself(term: String, bundleID: String) {
        #expect(TerminalApps.bundleIDs(for: term).first == bundleID)
    }

    @Test func theNameIsReadLoosely() {
        #expect(TerminalApps.bundleIDs(for: " ITERM.APP\n") == ["com.googlecode.iterm2"])
        #expect(TerminalApps.bundleIDs(for: "apple_terminal") == ["com.apple.Terminal"])
    }

    @Test func editorsBuiltFromVSCodeAllSayVSCodeSoEachIsTried() {
        let ids = TerminalApps.bundleIDs(for: "vscode")
        #expect(ids.first == "com.microsoft.VSCode")
        #expect(ids.contains("com.todesktop.230313mzl4w4u92"))   // Cursor
        #expect(ids.count == Set(ids).count)
    }

    @Test func tmuxAndStrangersNameNoApp() {
        // tmux says nothing about the terminal it runs in: better no jump than a wrong one.
        #expect(TerminalApps.bundleIDs(for: "tmux").isEmpty)
        #expect(TerminalApps.bundleIDs(for: "some-new-terminal").isEmpty)
        #expect(TerminalApps.bundleIDs(for: "").isEmpty)
        #expect(TerminalApps.bundleIDs(for: nil).isEmpty)
    }

    @Test func everyAppInTheTableIsAValidBundleIDUnderALowercaseName() {
        #expect(!TerminalApps.table.isEmpty)
        for (term, ids) in TerminalApps.table {
            #expect(term == term.lowercased())
            for id in ids { #expect(AppFocus.isBundleID(id), "\(id) for \(term)") }
        }
    }

    @Test(arguments: ["com.apple.Terminal", "dev.warp.Warp-Stable", "com.todesktop.230313mzl4w4u92", "org.alacritty", "a.b"])
    func aBundleIDIsLettersDigitsDotsAndHyphens(id: String) {
        #expect(AppFocus.isBundleID(id))
    }

    @Test(arguments: [
        "", "a", "ab", ".com.apple", "-com.apple.Terminal", "com.apple.Terminal ", "com apple", "com/apple/Terminal",
        "../../Applications/Evil", "com.apple.Terminal;open", "com.apple.Terminal\nx", "com.apple.Terminal\u{0}",
        "com.аpple.Terminal",   // a Cyrillic а
        "com.apple.Terminal*", "com.apple.$(id)", "com_apple_Terminal",
    ])
    func anythingElseIsNotABundleID(text: String) {
        #expect(!AppFocus.isBundleID(text))
    }

    @Test func aBundleIDHasALimit() {
        #expect(AppFocus.isBundleID("a." + String(repeating: "b", count: 98)))    // 100 characters
        #expect(!AppFocus.isBundleID("a." + String(repeating: "b", count: 99)))
    }

    @Test func theSessionsOwnAppComesBeforeAGuessFromTheTerminalName() {
        // Cursor's shells say "vscode": the bundle id the hook saw is the better witness.
        #expect(AppFocus.candidates(bundleID: "com.todesktop.230313mzl4w4u92", term: "vscode").first == "com.todesktop.230313mzl4w4u92")
        #expect(AppFocus.candidates(bundleID: "com.apple.Terminal", term: "iTerm.app") == ["com.apple.Terminal", "com.googlecode.iterm2"])
        #expect(AppFocus.candidates(bundleID: nil, term: "ghostty") == ["com.mitchellh.ghostty"])
        #expect(AppFocus.candidates(bundleID: "com.apple.Terminal", term: "Apple_Terminal") == ["com.apple.Terminal"])
    }

    @Test func aTerminalNameInPlaceOfTheBundleIDStillFindsTheApp() {
        // The island hands over one string, which is either.
        #expect(AppFocus.candidates(bundleID: "iTerm.app", term: nil) == ["com.googlecode.iterm2"])
        #expect(AppFocus.candidates(bundleID: "ghostty", term: nil) == ["com.mitchellh.ghostty"])
    }

    @Test func nothingUsableNamesNoApp() {
        #expect(AppFocus.candidates(bundleID: nil, term: nil).isEmpty)
        #expect(AppFocus.candidates(bundleID: "", term: "").isEmpty)
        #expect(AppFocus.candidates(bundleID: "../../bin/sh", term: "tmux").isEmpty)
        #expect(AppFocus.candidates(bundleID: "com.apple.Terminal;open", term: nil).isEmpty)
    }

    @Test func anAppThatIsNotRunningIsNotBroughtForward() {
        // Safe to run: nothing on this Mac has these names, so nothing can come to the front.
        #expect(AppFocus.activate(bundleID: "app.tishka.tests.nobody-5f1c", term: nil) == false)
        #expect(AppFocus.activate(bundleID: nil, term: "tmux") == false)
        #expect(AppFocus.activate(bundleID: nil, term: nil) == false)
        #expect(AppFocus.activate(appNamed: "No Such App 5f1c") == false)
        #expect(AppFocus.activate(appNamed: "") == false)
    }
}
