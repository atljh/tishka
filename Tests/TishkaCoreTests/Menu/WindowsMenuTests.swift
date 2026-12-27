import Testing
@testable import TishkaCore

@Suite struct WindowsMenuTests {
    @Test func offersOnlyWhatWorksThere() {
        for state in MenuFixture.variety {
            for row in buildWindowsMenu(state).flat {
                switch row.action {
                case nil: #expect(row.isSeparator || !row.children.isEmpty, "\(row.label) does nothing")
                case .connectHooks, .disconnectHooks, .openTile, .launchAtLogin, .open, .showLog, .dance, .showIsland, .quit: break
                case .setting(.form), .setting(.accent), .setting(.language), .setting(.set(.sessions, _)), .setting(.set(.sounds, _)), .setting(.set(.awake, _)): break
                case let action?: Issue.record("\(row.label): \(action)")
                }
            }
        }
    }

    @Test func hisLookIsChosenInTheMenu() throws {
        var settings = Settings()
        for form in MascotForm.allCases {
            MenuAction.Setting.form(form.rawValue).apply(to: &settings)
            #expect(settings.look.form == form)
            let rows = buildWindowsMenu(MenuFixture.state { $0.settings = settings }).flat
            #expect(rows.filter { if case .setting(.form) = $0.action { $0.checked } else { false } }.map(\.action) == [.setting(.form(form.rawValue))])
        }
        for preset in AccentPreset.all {
            MenuAction.Setting.accent(preset.id).apply(to: &settings)
            let rows = buildWindowsMenu(MenuFixture.state { $0.settings = settings })
            #expect(rows.row(.setting(.accent(preset.id)))?.checked == true && rows.row(.setting(.accent("")))?.checked == false)
        }
    }

    @Test func connectingIsOfferedFirstUntilItIsDone() {
        #expect(buildWindowsMenu(MenuFixture.state { $0.hooks = .notConnected }).first?.action == .connectHooks)
        let connected = buildWindowsMenu(MenuFixture.state())
        #expect(connected.row(.connectHooks) == nil && connected.row(.disconnectHooks) != nil)
    }
}
