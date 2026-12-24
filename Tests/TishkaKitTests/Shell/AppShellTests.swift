import AppKit
import Foundation
import ServiceManagement
import Testing
import TishkaCore
@testable import TishkaKit

/// The clicks the shell answers by itself. The settings live in memory; nothing is opened, asked or registered.
@MainActor @Suite struct AppShellTests {
    @Test func aSettingChosenInTheMenuIsStoredAtOnce() {
        let store = SettingsStore(file: nil)
        #expect(store.value.water && store.value.provider == "auto" && store.value.dictationKey == "fn")

        #expect(AppShell.perform(.setting(.set(.water, false)), settings: store))
        #expect(AppShell.perform(.setting(.provider("gemini")), settings: store))
        #expect(AppShell.perform(.setting(.dictationKey("rightOption")), settings: store))
        #expect(AppShell.perform(.setting(.display("builtin")), settings: store))

        var expected = Settings()
        expected.water = false; expected.provider = "gemini"; expected.dictationKey = "rightOption"; expected.display = "builtin"
        #expect(store.value == expected)
    }

    @Test(arguments: [MenuAction.connectHooks, .disconnectHooks, .toggleHandsFree, .openChat, .ask("Lock the screen"), .music(.next),
                      .toggleMic, .focus(true), .dance, .showIsland(false), .quit, .reopen])
    func whatBelongsToAnotherFeatureIsLeftToTheWiring(action: MenuAction) {
        let store = SettingsStore(file: nil)
        #expect(AppShell.perform(action, settings: store) == false)
        #expect(store.value == Settings())
    }

    @Test func outsideAnAppBundleLaunchAtLoginChangesNothing() {
        let store = SettingsStore(file: nil)
        #expect(LoginItem.status == .unavailable)
        #expect(LoginItem.set(true) == .unavailable)
        #expect(AppShell.perform(.launchAtLogin(true), settings: store))
        #expect(store.value.launchAtLogin == false)
    }

    @Test func theLoginItemsStateIsTheSystems() {
        #expect(LoginItem.state(.enabled) == .on)
        #expect(LoginItem.state(.notRegistered) == .off)
        #expect(LoginItem.state(.requiresApproval) == .needsApproval)
        #expect(LoginItem.state(.notFound) == .off)   // never registered on this Mac: it can still be switched on
    }

    @Test(arguments: ["https://github.com/atljh/tishka", "http://localhost:3000/x?y=1", "HTTPS://Example.com/meet"])
    func webLinksAreOpened(link: String) {
        #expect(AppShell.webURL(link)?.absoluteString == link)
    }

    @Test(arguments: [
        "", "github.com/atljh/tishka", "file:///etc/passwd", "javascript:alert(1)", "x-apple.systempreferences:com.apple.preference.security",
        "tel:+15551234567", "smb://server/share", "https://", "https:///nohost", "data:text/html,<b>x</b>", "tishka://anything",
    ])
    func nothingButAWebLinkIsEverOpened(link: String) {
        #expect(AppShell.webURL(link) == nil)
        // Called only for a link the line above saw refused, so that even a broken check opens nothing on this Mac.
        if AppShell.webURL(link) == nil { #expect(AppShell.open(link) == false) }
    }

    @Test func aProblemReportCarriesTheTwoVersionsAndNothingElse() throws {
        let url = AppShell.reportURL(version: "0.1.0", system: OperatingSystemVersion(majorVersion: 27, minorVersion: 3, patchVersion: 0))
        #expect(url?.absoluteString == "https://github.com/atljh/tishka/issues/new?template=bug_report.yml&version=0.1.0&macos=macOS%2027.3")

        // Nothing about the person: no user name, no home folder, no host name.
        let form = try #require(AppShell.reportURL())
        let live = try #require(URLComponents(url: form, resolvingAgainstBaseURL: false))
        #expect(live.queryItems?.map(\.name) == ["template", "version", "macos"])
        #expect(live.host == "github.com" && live.scheme == "https")
        let text = live.string ?? ""
        #expect(!text.contains(NSUserName()) && !text.contains(NSHomeDirectory()) && !text.contains(ProcessInfo.processInfo.hostName))
    }

    @Test func aPatchReleaseOfMacOSIsNamedInFull() {
        let url = AppShell.reportURL(version: "0.1.0", system: OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1))
        #expect(url?.absoluteString.hasSuffix("&macos=macOS%2026.0.1") == true)
    }

    @Test func thereIsNoLogToShowBeforeTheFirstLine() {
        let nowhere = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-no-log-\(UUID().uuidString).log")
        #expect(AppShell.showLog(nowhere) == false)   // safe to call: a missing file opens nothing
    }

    // MARK: Reopening
    // `AppShell.reopenAfterQuit()` itself is never called here: it would start the test runner again once the tests are over.

    @Test func aBundleIsOpenedAsAUserOpensItAndABareBinaryIsRunByItsPath() {
        #expect(AppShell.startCommand(bundle: URL(fileURLWithPath: "/Applications/Tishka.app"),
                                      executable: "/Applications/Tishka.app/Contents/MacOS/tishka") == ["/usr/bin/open", "-n", "/Applications/Tishka.app"])
        #expect(AppShell.startCommand(bundle: URL(fileURLWithPath: "/tmp/tishka/.build/debug"),
                                      executable: "/tmp/tishka/.build/debug/tishka") == ["/tmp/tishka/.build/debug/tishka"])
    }

    private func withFolder(_ body: (URL) async throws -> Void) async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-reopen-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await body(folder)
    }

    private func finished(_ process: Process) async throws -> Int32 {
        for _ in 0..<1000 where process.isRunning { try await Task.sleep(for: .milliseconds(10)) }
        try #require(!process.isRunning)
        return process.terminationStatus
    }

    @Test func theNextCopyStartsOnlyOnceTheOldOneHasGone() async throws {
        try await withFolder { folder in
            // What is started arrives as arguments, never as script text: this name must come out as a file, not as a command.
            let started = folder.appendingPathComponent("started; touch $(oops) \"x\"").path

            // Stands in for the running app: `cat` lives for as long as its input stays open.
            let old = Process(), input = Pipe()
            old.executableURL = URL(fileURLWithPath: "/bin/cat")
            old.standardInput = input
            old.standardOutput = FileHandle.nullDevice
            try old.run()

            // More patience than the app has: on a busy machine the pause below can take longer than its ten seconds.
            let waiter = AppShell.successor(to: old.processIdentifier, start: ["/usr/bin/touch", started], tries: 3000)
            try waiter.run()
            try await Task.sleep(for: .milliseconds(300))   // long enough for it to have looked, and looked again
            #expect(!FileManager.default.fileExists(atPath: started))
            #expect(waiter.isRunning)

            try input.fileHandleForWriting.close()   // the old one quits
            _ = try await finished(old)
            #expect(try await finished(waiter) == 0)
            #expect(FileManager.default.fileExists(atPath: started))
            #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 1)
        }
    }

    @Test func aQuitThatNeverHappensStartsNothing() async throws {
        try await withFolder { folder in
            let started = folder.appendingPathComponent("started").path
            // This process stays: after its last look the waiter must give up, or a later quit would start Tishka out of the blue.
            let waiter = AppShell.successor(to: ProcessInfo.processInfo.processIdentifier, start: ["/usr/bin/touch", started], tries: 1)
            try waiter.run()
            #expect(try await finished(waiter) != 0)
            #expect(!FileManager.default.fileExists(atPath: started))
        }
    }

    #if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
    /// The whole of "arrange, then quit", with a file being made in place of an app being opened:
    /// a process of its own arranges its successor and ends, as the app will.
    @Test func theSuccessorOutlivesTheProcessThatArrangedIt() async throws {
        // The other process cannot be handed a path, so both sides make it from this one's id.
        let started = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-reopen-\(getpid())-started").path
        defer { try? FileManager.default.removeItem(atPath: started) }
        await #expect(processExitsWith: .success) {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-reopen-\(getppid())-started").path
            try AppShell.successor(to: getpid(), start: ["/usr/bin/touch", file]).run()
        }
        for _ in 0..<500 where !FileManager.default.fileExists(atPath: started) { try await Task.sleep(for: .milliseconds(10)) }
        #expect(FileManager.default.fileExists(atPath: started))
    }
    #endif

    @Test func theMenusStateStartsFromTheSettingsAndWhatTheSystemSays() {
        var settings = Settings()
        settings.music = false; settings.provider = "local"
        let state = MenuState(reading: settings)

        #expect(state.settings == settings)
        #expect(state.loginItem == .unavailable)                       // the test runner is not an app bundle
        #expect(state.permissions[.microphone] == .unavailable)
        #expect(state.permissions[.automation] == .unavailable)
        #expect(state.permissions[.accessibility] == Permissions.status(.accessibility))
        #expect(state.permissions[.screen] == Permissions.status(.screen))
        #expect(state.displayCount == NSScreen.screens.count)
        #expect(state.version == AppInfo.version)
    }

    #if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
    /// In a process of its own: it switches the one global language, which would change the strings under every test running beside it.
    @Test func choosingALanguageSwitchesTheMenuAtOnce() async {
        await #expect(processExitsWith: .success) {
            await MainActor.run {
                let store = SettingsStore(file: nil)
                var heard: [String] = []
                store.observe { _, _ in heard.append(tr("en", "ru")) }

                AppShell.perform(.setting(.language("ru")), settings: store)
                #expect(store.value.language == "ru")
                #expect(buildMenu(MenuState()).last?.label == "Завершить Тишку (v\(AppInfo.version))")
                AppShell.perform(.setting(.language("en")), settings: store)
                #expect(buildMenu(MenuState()).last?.label == "Quit Tishka (v\(AppInfo.version))")
                // Whoever redraws when the settings change must already find the new language.
                #expect(heard == ["ru", "en"])
            }
        }
    }
    #endif
}
