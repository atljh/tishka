import Foundation
import Testing
@testable import TishkaCore

/// The rows at the top level of the menu: connecting, talking, what is going on right now, leaving.
@Suite struct MenuBuilderTests {
    private typealias F = MenuFixture

    // MARK: Claude Code

    @Test func aNewUserSeesTheOfferToConnectFirst() {
        let menu = buildMenu(MenuState())   // the defaults are a first launch: nothing connected yet
        #expect(menu.first?.action == .connectHooks)
        #expect(menu.first?.enabled == true)
        #expect(menu.dropFirst().first?.isSeparator == true)
        #expect(menu.row(.disconnectHooks) == nil)
    }

    @Test func onceConnectedTheOfferIsGoneAndDisconnectingIsATickInASubmenu() {
        let menu = F.menu { $0.hooks = .connected }
        #expect(menu.first?.action == .toggleHandsFree)
        #expect(menu.row(.connectHooks) == nil)
        #expect(menu.row(.disconnectHooks)?.checked == true)
        #expect(menu.parent(of: .disconnectHooks) != nil)
    }

    @Test func anOutdatedConnectionOffersToRefreshItAndCanStillBeRemoved() {
        let menu = F.menu { $0.hooks = .outdated }
        #expect(menu.first?.action == .connectHooks)
        #expect(menu.first?.label != buildMenu(MenuState()).first?.label)   // "update" must not read as "connect"
        #expect(menu.row(.disconnectHooks) != nil)
    }

    @Test func unreadableSettingsStillLeaveSomethingToClickAndSayWhatIsWrong() {
        let menu = F.menu { $0.hooks = .unreadable("Not valid JSON, line 3: ~/.claude/settings.json was left alone.") }
        #expect(menu.first?.action == .connectHooks)
        #expect(menu.first?.enabled == true)
        #expect(menu.first?.sublabel == "Not valid JSON, line 3: ~/.claude/settings.json was left alone.")
        #expect(menu.row(.disconnectHooks) == nil)
    }

    @Test func hooksThatNothingComesOfLeadTheMenuWithTheReason() {
        let menu = F.menu { $0.hooks = .silent("Your organization allows only its own hooks.") }
        #expect(menu.first?.action == .connectHooks)
        #expect(menu.first?.sublabel == "Your organization allows only its own hooks.")
        #expect(menu.first?.label != buildMenu(MenuState()).first?.label)
        #expect(menu.row(.disconnectHooks) != nil)   // they are in the file: they can be taken out
    }

    @Test func withoutClaudeOnThisMacTheOfferSaysWhyNoSessionShows() {
        let menu = buildMenu(MenuFixture.state { $0.hooks = .notConnected; $0.claudeFound = false })
        #expect(menu.first?.action == .connectHooks)
        #expect(menu.first?.sublabel?.contains("`claude`") == true)
    }

    // MARK: Talking to him

    @Test func theListeningRowIsTickedExactlyWhileHandsFreeIsOn() {
        let on = F.menu { $0.handsFree = true }.row(.toggleHandsFree)
        #expect(on?.checked == true)
        #expect(on?.hotKey == .handsFree)
        #expect(F.menu { $0.handsFree = false }.row(.toggleHandsFree)?.checked == false)
    }

    @Test func aHotKeyTheSystemRefusedIsExplainedInsteadOfShown() {
        let menu = F.menu { $0.refusedHotKeys = [.handsFree, .chat, .chatToo, .micMute] }
        #expect(menu.row(.toggleHandsFree)?.hotKey == nil)
        #expect(menu.row(.toggleHandsFree)?.sublabel?.contains("⇧⌘Space") == true)
        #expect(menu.row(.openChat)?.hotKey == nil && menu.row(.openChat)?.sublabel?.contains("⌥⇧Space") == true)
        // Where macOS switches the input source with the first one, there is the second.
        let other = F.menu { $0.refusedHotKeys = [.chat] }.row(.openChat)
        #expect(other?.hotKey == .chatToo && other?.sublabel?.contains("⌃Space") == true && F.menu().row(.openChat)?.sublabel == nil)
        #expect(F.menu { $0.settings.chatKey = "command" }.row(.openChat)?.hotKey == .chatCommand)
        #expect(F.menu { $0.settings.chatKey = "command"; $0.refusedHotKeys = [.chatCommand] }.row(.openChat)?.hotKey == .chatToo)
        #expect(menu.row(.toggleMic)?.hotKey == nil)
        #expect(menu.row(.toggleMic)?.sublabel?.contains("⌥⇧M") == true)
    }

    @Test func theChatCanBeOpenedToType() {
        #expect(F.menu().row(.openChat)?.enabled == true && F.menu().row(.openChat)?.hotKey == .chat)
    }

    @Test func sixExamplesSendThePromptWithoutItsQuotes() {
        let prompts = F.menu().flat.compactMap { row -> (label: String, text: String)? in
            if case .ask(let text)? = row.action { return (row.label, text) }
            return nil
        }
        #expect(prompts.count == 6)
        #expect(prompts.map(\.text).contains("Lock the screen"))
        for prompt in prompts {
            #expect(prompt.label == "“\(prompt.text)”")
        }
    }

    // MARK: Right now

    @Test func theSessionsAreInTheMenuForWhoeverHasNoPointer() {
        let tile = Tile(id: "web", kind: .waiting, mark: .icon(.question), tint: .attention, title: "Fix the login\nform", status: "Needs you",
                        activity: "ready to deploy?")
        let menu = F.menu { $0.sessions = [tile]; $0.summary = "1 needs you" }
        let sessions = menu.parent(of: .openTile("web"))
        #expect(sessions?.label == "Sessions")
        #expect(sessions?.sublabel == "1 needs you")
        #expect(sessions?.children.map(\.label) == ["Fix the login form"])
        #expect(sessions?.children.first?.sublabel == "Needs you · ready to deploy?")
        #expect(!F.menu().contains { $0.label == "Sessions" })   // none: no empty submenu
    }

    @Test func aSongGetsItsOwnControls() {
        let menu = F.menu { $0.track = .init(player: "Music", name: "Midnight City", artist: "M83", playing: true) }
        let song = menu.parent(of: .music(.playPause))
        #expect(song?.label == "Midnight City · M83")
        #expect(song?.children.map(\.action) == [.music(.playPause), .music(.next), .music(.previous)])
        #expect(song?.children.first?.label == "Pause")

        let paused = F.menu { $0.track = .init(player: "Music", name: "Midnight City", artist: "M83", playing: false) }
        #expect(paused.row(.music(.playPause))?.label == "Play")
    }

    @Test func withoutASongOrWithMusicSwitchedOffThereAreNoControls() {
        #expect(F.menu { $0.track = nil }.row(.music(.playPause)) == nil)
        let off = F.menu {
            $0.track = .init(player: "Music", name: "Midnight City", artist: "M83", playing: true)
            $0.settings.music = false
        }
        #expect(off.row(.music(.playPause)) == nil)
    }

    @Test func aSongWithoutAnArtistHasNoDanglingDot() {
        let menu = F.menu { $0.track = .init(player: "Music", name: "Midnight City", artist: "  ", playing: true) }
        #expect(menu.parent(of: .music(.next))?.label == "Midnight City")
    }

    @Test func aSongNameFromOutsideIsFlattenedAndCutByCharacter() {
        let family = "👨‍👩‍👧‍👦"   // one Character, seven scalars: cutting by anything smaller would break it
        let menu = F.menu { $0.track = .init(player: "Music", name: "one\ntwo\t" + String(repeating: family, count: 200), artist: "", playing: true) }
        let label = menu.parent(of: .music(.next))?.label ?? ""
        #expect(label.hasPrefix("one two "))
        #expect(label.hasSuffix(family + "…"))
        #expect(label.count == 61)   // sixty characters and the ellipsis
    }

    @Test func aSongNameWithNothingToSeeInItIsNoName() {
        // Zero-width space, joiner, byte-order mark, left-to-right mark, word joiner: not control, not white space, and not ink.
        let invisible = "\u{200B}\u{200D}\u{FEFF}\u{200E}\u{2060}"
        func title(_ name: String, _ artist: String) -> String? {
            F.menu { $0.track = .init(player: "Music", name: name, artist: artist, playing: true) }.parent(of: .music(.next))?.label
        }
        #expect(title(invisible, "") == "Now playing")
        #expect(title(invisible, "M83") == "M83")
        #expect(title("\u{200B} \u{2060}\n\u{FEFF}", "") == "Now playing")   // nor do spaces between them make it one
        #expect(title("\u{2800}", "") == "Now playing")                        // the Braille blank: a symbol drawn as nothing
        #expect(title("Midnight\u{200B}City", "") == "Midnight\u{200B}City")    // inside a name they stay: emoji and some scripts need them
    }

    @Test func aSongNameIsBoundedInSizeAndNotOnlyInCharacters() {
        // One Character: a letter under 200 000 accents. Sixty of those would still count as sixty characters.
        let pile = "a" + String(repeating: "\u{0301}", count: 200_000)
        func title(_ name: String, _ artist: String) -> String {
            F.menu { $0.track = .init(player: "Music", name: name, artist: artist, playing: true) }.parent(of: .music(.next))?.label ?? ""
        }
        let cut = title("Midnight City " + pile + " tail", "")
        #expect(cut == "Midnight City…")   // what fits whole, and a sign that there was more
        #expect(title(pile, "M83") == "M83")
        #expect(title(pile, "") == "Now playing")
        #expect(title(String(repeating: "e\u{0301}", count: 2_000), "").unicodeScalars.count < 1_000)
    }

    @Test func theMicRowSaysWhatAClickWouldDo() {
        let live = F.menu { $0.mic = .on }.row(.toggleMic)
        #expect(live?.label == "Mute my mic")
        #expect(live?.hotKey == .micMute)
        #expect(live?.sublabel == nil)

        let muted = F.menu { $0.mic = .muted }.row(.toggleMic)
        #expect(muted?.label == "Unmute my mic")
        #expect(muted?.sublabel != nil)
    }

    @Test func aMicThatCannotBeMutedIsADisabledRowThatSaysSo() {
        let menu = F.menu { $0.mic = .unavailable }
        #expect(menu.row(.toggleMic) == nil)
        let row = menu.first { $0.label == "Mute my mic" }
        #expect(row?.enabled == false)
        #expect(row?.sublabel != nil)
    }

    @Test(arguments: [(720.0, "12"), (20.0, "1"), (90.0, "2"), (29.0, "1"), (5400.0, "90")])
    func aRunningFocusSessionCanBeStoppedAndSaysHowLongIsLeft(seconds: Double, minutes: String) {
        let end = F.now.addingTimeInterval(seconds)
        let menu = F.menu { $0.focus = .work(until: end) }
        #expect(menu.row(.focus(true)) == nil)
        #expect(menu.row(.focus(false))?.sublabel == "\(minutes) min left")
        // The break too: what runs then would begin the next block by itself.
        let rest = F.menu { $0.focus = .rest(until: end) }
        #expect(rest.row(.focus(true)) == nil)
        #expect(rest.row(.focus(false))?.sublabel == "Break, \(minutes) min left")
    }

    @Test func withNoFocusSessionTheRowStartsOne() {
        #expect(F.menu { $0.focus = .off }.row(.focus(true)) != nil)
        #expect(F.menu { $0.focus = .off }.row(.focus(false)) == nil)
    }

    // MARK: Leaving

    @Test func theHideRowFollowsWhatIsOnScreen() {
        let visible = F.menu { $0.islandVisible = true }
        #expect(visible.row(.showIsland(false))?.sublabel != nil)   // says how to get him back
        #expect(visible.row(.showIsland(true)) == nil)

        let hidden = F.menu { $0.islandVisible = false }
        #expect(hidden.row(.showIsland(true)) != nil)
        #expect(hidden.row(.showIsland(false)) == nil)
    }

    @Test func quitIsLastAndNamesTheRunningVersion() {
        let menu = F.menu { $0.version = "9.8.7" }
        #expect(menu.last?.action == .quit)
        #expect(menu.last?.label.contains("9.8.7") == true)
        #expect(menu.last?.hotKey == .quit)
    }

    @Test func helpOpensTheRepositoryReportsAProblemAndShowsTheLog() {
        let menu = F.menu()
        #expect(menu.row(.open(AppInfo.repoURL)) != nil)
        #expect(menu.row(.reportProblem) != nil)
        #expect(menu.row(.showLog) != nil)
        #expect(menu.row(.dance) != nil)
    }

    // MARK: The shape of every menu

    @Test func everyMenuIsWellFormed() {
        for state in F.variety {
            let menu = buildMenu(state)
            #expect(!menu.isEmpty)
            check(menu, path: "menu")
        }
    }

    private func check(_ rows: [MenuItem], path: String) {
        #expect(rows.first?.isSeparator == false, "\(path) starts with a separator")
        #expect(rows.last?.isSeparator == false, "\(path) ends with a separator")
        for (index, row) in rows.enumerated() {
            let place = "\(path) › \(row.label)"
            if row.isSeparator {
                #expect(index > 0 && !rows[index - 1].isSeparator, "\(path) has two separators in a row")
                continue
            }
            #expect(!row.label.isEmpty, "\(path) has a row without a label")
            #expect(!row.label.contains("—") && row.sublabel?.contains("—") != true, "\(place) has an em dash")
            #expect(row.sublabel != "", "\(place) has an empty second line")
            if row.children.isEmpty {
                // A row that can be clicked must mean something, and a row that means something must be clickable.
                #expect(row.enabled == (row.action != nil), "\(place) is enabled without an action, or the reverse")
            } else {
                #expect(row.action == nil && row.enabled, "\(place) is a submenu with an action, or a disabled one")
                check(row.children, path: place)
            }
        }
    }
}
