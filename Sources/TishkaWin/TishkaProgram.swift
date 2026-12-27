#if os(Windows)
import Foundation
import TishkaCore
import WinSDK

/// The two programs. Windows wants to know beforehand whether one speaks to a console, so there is one for each: `tishka.exe` has
/// the commands and is what the hooks start, `TishkaApp.exe` is the app. They lie side by side.
public enum TishkaProgram {
    private static var folder: URL { (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).deletingLastPathComponent() }
    static var app: URL { folder.appendingPathComponent("TishkaApp.exe") }

    /// `TishkaApp.exe`.
    @MainActor public static func runApp() {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
        let settings = SettingsStore()
        L10n.language = L10n.resolve(settings.value.language)
        if EventServer.ping() {
            // Somebody opened him again: whoever does that is looking for him.
            let other = Shell.className.wide { FindWindowW($0, nil) }
            PostMessageW(other, Shell.calling, 0, 0)
            return
        }
        let tishka = TishkaWindows(settings: settings)
        tishka.start()
        withExtendedLifetime(tishka) { tishka.run() }
    }

    /// `tishka.exe`. Without a command it opens the app.
    @MainActor public static func runCommand() -> Int32 {
        let arguments = Array(CommandLine.arguments.dropFirst())
        if arguments.first == "hook" { return hook(Array(arguments.dropFirst())) }   // before anything else: this one is in a hurry
        SetConsoleOutputCP(UINT(CP_UTF8))
        L10n.language = L10n.resolve(SettingsStore().value.language)
        if let status = CLI.run(arguments) { return status }
        let opened = app.path.wide { program in "open".wide { UInt(bitPattern: ShellExecuteW(nil, $0, program, nil, nil, SW_SHOWNORMAL)) } }
        return opened > 32 ? 0 : 1   // up to 32 are errors
    }

    /// `tishka hook [socket] #tishka`: what Claude Code runs. Always succeeds and says nothing.
    private static func hook(_ arguments: [String]) -> Int32 {
        let payload = FileHandle.standardInput.readDataToEndOfFile()
        let socket = arguments.first.flatMap { $0 == AppInfo.hookMarker ? nil : URL(fileURLWithPath: $0) }
        HookPost.send(payload, app: SessionWindow.find(), term: ProcessInfo.processInfo.environment["TERM_PROGRAM"], socket: socket)
        return 0
    }
}
#endif
