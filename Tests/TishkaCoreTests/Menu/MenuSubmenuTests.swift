import Foundation
import Testing
@testable import TishkaCore

/// The submenus: ticks, the brain, permissions, language, display, the login item.
@Suite struct MenuSubmenuTests {
    private typealias F = MenuFixture

    // MARK: Ticks

    @Test(arguments: MenuAction.Flag.allCases)
    func everyTickShowsItsSettingAndAsksForTheOpposite(flag: MenuAction.Flag) throws {
        for on in [true, false] {
            // Start with every switch on, so no tick is disabled because the one it depends on is off.
            var json = Dictionary(uniqueKeysWithValues: MenuAction.Flag.allCases.map { ($0.rawValue, true) })
            json[flag.rawValue] = on
            let settings = Settings.decode(try JSONEncoder().encode(json))
            let menu = F.menu { $0.settings = settings }
            #expect(menu.row(.setting(.set(flag, !on)))?.checked == on)
            #expect(menu.row(.setting(.set(flag, on))) == nil)
        }
    }

    @Test func aTickThatHangsOnAnotherCannotBeClickedWhileThatOneIsOff() {
        let noMeetings = F.menu { $0.settings.meetings = false; $0.settings.cameraCheck = true }
        #expect(noMeetings.row(.setting(.set(.cameraCheck, false))) == nil)

        let noSessions = F.menu { $0.settings.sessions = false }
        #expect(noSessions.row(.setting(.set(.agentScan, false))) == nil)

        let noDictation = F.menu { $0.settings.dictation = false }
        #expect(noDictation.row(.setting(.dictationKey("fn"))) == nil)
        #expect(noDictation.row(.setting(.dictationKey("rightOption"))) == nil)
        #expect(noDictation.row(.setting(.set(.dictationTidy, false))) == nil)
        #expect(noDictation.row(.setting(.set(.dictation, true))) != nil)   // the way back stays
    }

    @Test func heListensInEnglishUntilAnotherLanguageIsChosen() {
        let fresh = F.menu { $0.settings = Settings() }
        #expect(fresh.row(.setting(.voiceLanguage("en-US")))?.checked == true && fresh.row(.setting(.voiceLanguage("ru-RU")))?.checked == false)
        #expect(fresh.parent(of: .setting(.voiceLanguage("en-US")))?.label == "You speak: English")
        let russian = F.menu { $0.settings.voiceLanguage = "ru-RU" }
        #expect(russian.row(.setting(.voiceLanguage("ru-RU")))?.checked == true && russian.row(.setting(.voiceLanguage("en-US")))?.checked == false)
        // What only the settings file can say has a row while it is chosen.
        for (written, id) in [("sv-SE", "sv-SE"), ("system", "system"), ("", "system")] {
            #expect(F.menu { $0.settings.voiceLanguage = written }.row(.setting(.voiceLanguage(id)))?.checked == true)
        }
    }

    @Test func theDictationKeyIsAChoiceOfTwoAndTheMenuSaysWhichOneIsHeld() {
        let fn = F.menu { $0.settings.dictationKey = "fn" }
        #expect(fn.row(.setting(.dictationKey("fn")))?.checked == true)
        #expect(fn.row(.setting(.dictationKey("rightOption")))?.checked == false)
        #expect(fn.parent(of: .setting(.dictationKey("fn")))?.sublabel == "Hold fn anywhere, or press it twice")

        let option = F.menu { $0.settings.dictationKey = "rightOption" }
        #expect(option.row(.setting(.dictationKey("fn")))?.checked == false)
        #expect(option.row(.setting(.dictationKey("rightOption")))?.checked == true)
        #expect(option.parent(of: .setting(.dictationKey("fn")))?.sublabel == "Hold right Option anywhere, or press it twice")

        let off = F.menu { $0.settings.dictation = false }
        #expect(off.parent(of: .setting(.set(.dictation, true)))?.sublabel == "Off")
    }

    // MARK: Brain

    private func brainRows(_ menu: [MenuItem]) -> [MenuItem] {
        (menu.parent(of: .openKeys)?.children ?? []).filter { row in
            if case .setting(.provider)? = row.action { return true }
            return false
        }
    }

    @Test func theBrainSubmenuListsAutomaticThenTheFourBrainsThenTheKeys() {
        let submenu = F.menu().parent(of: .openKeys)?.children ?? []
        #expect(submenu.map(\.action) == [
            .setting(.provider("auto")), .setting(.provider("claude")), .setting(.provider("gemini")),
            .setting(.provider("local")), .setting(.provider("apple")), nil, .openKeys,
        ])
        #expect(submenu.dropLast().last?.isSeparator == true)
    }

    @Test(arguments: [("auto", "auto"), ("claude", "claude"), ("gemini", "gemini"), ("local", "local"), ("apple", "apple"),
                      ("", "auto"), ("gpt", "auto")])
    func exactlyOneBrainIsChosenAndAnUnknownChoiceMeansAutomatic(setting: String, chosen: String) {
        let rows = brainRows(F.menu { $0.settings.provider = setting })
        #expect(rows.filter(\.checked).map(\.action) == [.setting(.provider(chosen))])
    }

    @Test func theSubmenuTitleNamesTheChosenBrain() {
        let title = F.menu { $0.settings.provider = "gemini" }.parent(of: .openKeys)?.label
        #expect(title == "Brain: Gemini")
    }

    @Test func automaticSaysWhoAnswersRightNowOrThatNobodyCan() {
        let claude = F.menu { $0.settings.provider = "auto"; $0.brains = [LLMCapabilities(provider: .claude, images: true, tools: true)] }.parent(of: .openKeys)
        #expect(claude?.label == "Brain: automatic")
        #expect(claude?.sublabel == "Claude answers now")

        let nobody = F.menu {
            $0.settings.provider = "auto"
            $0.brains = [LLMCapabilities(provider: .claude, images: false, tools: false, problem: "Nothing to think with yet")]
        }.parent(of: .openKeys)
        #expect(nobody?.sublabel == "Nobody can answer yet")
    }

    @Test func aBrainThatCannotAnswerSaysWhyAndCanStillBeChosen() {
        let menu = F.menu {
            $0.settings.provider = "gemini"
            $0.brains = [LLMCapabilities(provider: .claude, images: true, tools: true),
                         LLMCapabilities(provider: .gemini, images: true, tools: true, problem: "No GEMINI_API_KEY yet"),
                         LLMCapabilities(provider: .apple, images: false, tools: false, problem: "Needs macOS 26")]
        }
        #expect(menu.row(.setting(.provider("gemini")))?.sublabel == "No GEMINI_API_KEY yet")
        #expect(menu.row(.setting(.provider("gemini")))?.enabled == true)
        #expect(menu.row(.setting(.provider("apple")))?.sublabel == "Needs macOS 26")
        #expect(menu.row(.setting(.provider("claude")))?.sublabel == nil)                 // ready: nothing to say
        #expect(menu.parent(of: .openKeys)?.sublabel == "No GEMINI_API_KEY yet")         // the chosen one's trouble shows without opening the submenu
    }

    @Test func aLongReasonIsCutToFitAMenu() {
        let sentence = String(repeating: "word ", count: 40)
        let menu = F.menu { $0.brains = [LLMCapabilities(provider: .local, images: true, tools: true, problem: sentence)] }
        // Eighty characters hold sixteen of these words; the cut leaves no space hanging before the ellipsis.
        #expect(menu.row(.setting(.provider("local")))?.sublabel == Array(repeating: "word", count: 16).joined(separator: " ") + "…")
    }

    @Test func aComplaintWithNothingToSeeInItStillSaysTheBrainCannotAnswer() {
        let menu = F.menu {
            $0.settings.provider = "gemini"
            $0.brains = [LLMCapabilities(provider: .gemini, images: true, tools: true, problem: "\u{200B}\u{FEFF}"),
                         LLMCapabilities(provider: .local, images: true, tools: true, problem: "a" + String(repeating: "\u{0301}", count: 5_000))]
        }
        // A blank second line would read as "ready".
        #expect(menu.row(.setting(.provider("gemini")))?.sublabel == "Can't answer right now")
        #expect(menu.row(.setting(.provider("local")))?.sublabel == "Can't answer right now")
        #expect(menu.parent(of: .openKeys)?.sublabel == "Can't answer right now")
    }

    @Test func beforeAnybodyHasReportedAutomaticMakesNoClaim() {
        // The wiring asks the brains in the background. Until it has heard, "nobody can answer" would be a guess.
        let unknown = F.menu { $0.settings.provider = "auto"; $0.brains = [] }.parent(of: .openKeys)
        #expect(unknown?.label == "Brain: automatic")
        #expect(unknown?.sublabel == nil)
    }

    @Test func aBrainNobodyReportedOnGetsAPlainDescriptionNotAComplaint() {
        let menu = F.menu { $0.brains = [] }
        #expect(menu.row(.setting(.provider("claude")))?.sublabel == "Key: ANTHROPIC_API_KEY")
        #expect(menu.row(.setting(.provider("gemini")))?.sublabel == "Key: GEMINI_API_KEY")
    }

    // MARK: Permissions

    private func permissionRows(_ menu: [MenuItem]) -> (parent: MenuItem?, rows: [MenuItem]) {
        let parent = menu.flat.first { row in row.children.contains { $0.action == .allow(.microphone) || $0.label == "Microphone" } }
        // The permissions themselves: what follows the line is the offer to reopen.
        return (parent, Array((parent?.children ?? []).prefix { !$0.isSeparator }))
    }

    @Test func aGrantedPermissionIsTickedAndInertAMissingOneAsksForAClick() {
        let menu = F.menu { $0.permissions = [.microphone: .granted, .speech: .denied, .accessibility: .notDetermined] }
        let rows = permissionRows(menu).rows
        let mic = rows.first { $0.label == "Microphone" }
        #expect(mic?.checked == true)
        #expect(mic?.enabled == false)
        #expect(mic?.sublabel == nil)
        for kind in [Permission.speech, .accessibility, .screen] {   // refused, never asked, and never reported
            let row = menu.row(.allow(kind))
            #expect(row?.checked == false)
            #expect(row?.sublabel != nil)
        }
    }

    @Test func aRefusedPermissionSaysTheClickLeadsToSystemSettings() {
        // Once refused, macOS shows no prompt again: "click to allow" would promise what the click cannot do.
        let menu = F.menu { $0.permissions = [.microphone: .denied, .speech: .notDetermined] }
        let refused = menu.row(.allow(.microphone))?.sublabel, unasked = menu.row(.allow(.speech))?.sublabel
        #expect(refused?.contains("System Settings") == true)
        #expect(unasked?.contains("System Settings") == false)
        #expect(refused != unasked)
    }

    @Test func automationHasARowOnlyWhenTheSystemHasAnAnswer() {
        // macOS speaks about automation only for a player that is running. No player: no row, rather than a guess.
        let silent = F.menu { $0.settings.music = true; $0.permissions = [.microphone: .granted] }
        #expect(silent.row(.allow(.automation)) == nil)
        #expect(permissionRows(silent).rows.count == 4)
        #expect(permissionRows(silent).parent?.sublabel == "1 of 4 allowed")

        let asked = F.menu { $0.settings.music = true; $0.permissions = [.automation: .notDetermined] }
        #expect(asked.row(.allow(.automation)) != nil)
        #expect(permissionRows(asked).parent?.sublabel == "0 of 5 allowed")
    }

    @Test func aFreshInstallWantsNeitherTheCalendarNorTheCamera() {
        let menu = F.menu { $0.settings = Settings(); $0.permissions = [:] }
        #expect(menu.row(.allow(.calendar)) == nil && menu.row(.allow(.camera)) == nil)
    }

    /// Since macOS 27.3 the click opens a list without a switch: the row says what to press there.
    @Test func whereThereIsNoSwitchTheRowSaysWhatToPress() {
        func said(_ wholeMac: String?) -> String? {
            F.menu { $0.permissions = [.accessibility: .notDetermined]; $0.wholeMac = wholeMac }.row(.allow(.accessibility))?.sublabel
        }
        #expect(said("Override System Protections") == "Not allowed yet · click, then + › Tishka › Override System Protections")
        #expect(said(nil) == "Not allowed yet · click to allow")
    }

    /// What he says about a missing permission leads to its row, by the row's own name.
    @Test func hisWordsAboutAPermissionNameItsRow() {
        for permission in Permission.allCases {
            #expect(permission.allowIt == "Allow it in my menu: Permissions › \(permission.name).")
        }
        let menu = F.menu { $0.permissions = [.accessibility: .notDetermined, .screen: .notDetermined, .speech: .notDetermined] }
        for permission in [Permission.accessibility, .screen, .speech] {
            #expect(menu.row(.allow(permission))?.label == permission.name && menu.flat.contains { $0.label == "Permissions" })
        }
    }

    @Test func theCounterCountsOnlyPermissionsThatCanBeAsked() {
        let menu = F.menu {
            $0.settings.meetings = false; $0.settings.music = false
            $0.permissions = [.microphone: .granted, .speech: .granted, .accessibility: .denied, .screen: .unavailable]
        }
        #expect(permissionRows(menu).parent?.sublabel == "2 of 3 allowed")
    }

    @Test func aPermissionThisBuildCannotAskForIsDisabledAndSaysSo() {
        let menu = F.menu { $0.permissions = Dictionary(uniqueKeysWithValues: Permission.allCases.map { ($0, .unavailable) }) }
        let (parent, rows) = permissionRows(menu)
        #expect(parent?.sublabel == nil)   // nothing can be counted
        #expect(!rows.isEmpty)
        for row in rows {
            #expect(row.enabled == false)
            #expect(row.checked == false)
            #expect(row.sublabel != nil)
        }
    }

    @Test func onlyPermissionsOfFeaturesThatAreOnAreListed() {
        let lean = F.menu {
            $0.settings.meetings = false; $0.settings.music = false; $0.settings.cameraCheck = true
            $0.permissions = [.automation: .notDetermined]
        }
        #expect(permissionRows(lean).rows.map(\.action) == [.allow(.microphone), .allow(.speech), .allow(.accessibility), .allow(.screen)])

        let meetings = F.menu { $0.settings.meetings = true; $0.settings.cameraCheck = false; $0.settings.music = false }
        #expect(permissionRows(meetings).rows.last?.action == .allow(.calendar))

        let full = F.menu {
            $0.settings.meetings = true; $0.settings.cameraCheck = true; $0.settings.music = true
            $0.permissions = [.automation: .notDetermined]
        }
        #expect(permissionRows(full).rows.map(\.action) == [
            .allow(.microphone), .allow(.speech), .allow(.accessibility), .allow(.screen),
            .allow(.calendar), .allow(.camera), .allow(.automation),
        ])
    }

    @Test func whileTheScreenIsNotAllowedThePermissionsOfferToReopenTishka() {
        // A running app keeps the answer it had at launch: only a process started after the grant sees it.
        let missing = F.menu { $0.permissions = [.screen: .notDetermined] }
        #expect(missing.row(.reopen)?.enabled == true)
        #expect(missing.row(.reopen)?.sublabel != nil)   // says why
        let submenu = permissionRows(missing).parent?.children ?? []
        #expect(submenu.last?.action == .reopen)         // after the permissions, behind a line
        #expect(submenu.dropLast().last?.isSeparator == true)

        #expect(F.menu { $0.permissions = [:] }.row(.reopen) != nil)   // never reported counts as never asked
        #expect(F.menu { $0.permissions = [.screen: .denied] }.row(.reopen) != nil)   // switched on in System Settings, it is just as unseen
        #expect(F.menu { $0.permissions = [.screen: .granted] }.row(.reopen) == nil)
        #expect(F.menu { $0.permissions = [.screen: .unavailable] }.row(.reopen) == nil)
    }

    // MARK: Language, display, login item

    @Test(arguments: [("system", "system"), ("en", "en"), ("ru", "ru"), ("de", "system")])
    func languageIsAChoiceOfThreeAndAnythingElseFollowsTheSystem(setting: String, chosen: String) {
        let menu = F.menu { $0.settings.language = setting }
        let rows = menu.parent(of: .setting(.language("ru")))?.children ?? []
        #expect(rows.map(\.action) == [.setting(.language("system")), .setting(.language("en")), .setting(.language("ru"))])
        #expect(rows.filter(\.checked).map(\.action) == [.setting(.language(chosen))])
        #expect(Array(rows.map(\.label).suffix(2)) == ["English", "Русский"])   // each in its own language, whatever the menu's
    }

    @Test func theDisplayChoiceAppearsOnlyWhenThereIsOneToMake() {
        #expect(F.menu { $0.displayCount = 1 }.row(.setting(.display("builtin"))) == nil)
        #expect(F.menu { $0.displayCount = 2; $0.hasBuiltInDisplay = false }.row(.setting(.display("builtin"))) == nil)

        let two = F.menu { $0.displayCount = 2; $0.hasBuiltInDisplay = true; $0.settings.display = "builtin" }
        #expect(two.row(.setting(.display("builtin")))?.checked == true)
        #expect(two.row(.setting(.display("primary")))?.checked == false)
        let primary = F.menu { $0.displayCount = 3; $0.settings.display = "primary" }
        #expect(primary.row(.setting(.display("primary")))?.checked == true)
    }

    @Test func launchAtLoginShowsTheRealStateAndAsksForTheOther() {
        #expect(F.menu { $0.loginItem = .off }.row(.launchAtLogin(true))?.checked == false)
        #expect(F.menu { $0.loginItem = .on }.row(.launchAtLogin(false))?.checked == true)

        let waiting = F.menu { $0.loginItem = .needsApproval }
        #expect(waiting.row(.launchAtLogin(true))?.sublabel != nil)   // a second click takes the user to the approval
        #expect(waiting.row(.launchAtLogin(false)) == nil)
    }

    @Test func outsideAnAppBundleLaunchAtLoginIsDisabledAndSaysWhy() {
        let menu = F.menu { $0.loginItem = .unavailable }
        #expect(menu.row(.launchAtLogin(true)) == nil)
        #expect(menu.row(.launchAtLogin(false)) == nil)
        let row = menu.parent(of: .setting(.set(.awake, false)))?.children.first { $0.label == "Launch at login" }
        #expect(row?.enabled == false)
        #expect(row?.sublabel != nil)
    }
}
