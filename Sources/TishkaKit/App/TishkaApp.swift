import AppKit
import TishkaCore

/// Entry point of the Mac side. `tishka` with no arguments is the app; with a command it is a small CLI.
public enum TishkaApp {
    @MainActor public static func main() {
        let settings = SettingsStore()
        L10n.language = L10n.resolve(settings.value.language)
        if let status = CLI.run(Array(CommandLine.arguments.dropFirst()), extra: Pictures.commands) { exit(status) }
        if EventServer.ping() {   // somebody already answers on the socket: two islands would fight over one notch
            print(tr("\(AppInfo.name) is already running.", "\(AppInfo.name) уже запущен."))
            // Opened from the Finder, nobody reads that: he shows himself instead (`applicationShouldHandleReopen`).
            let others = Bundle.main.bundleIdentifier.map(NSRunningApplication.runningApplications(withBundleIdentifier:)) ?? []
            if let running = others.first(where: { $0 != .current })?.bundleURL { NSWorkspace.shared.open(running) }
            exit(0)
        }
        let app = NSApplication.shared
        let tishka = Tishka(settings: settings)   // the app does not keep its delegate alive
        app.delegate = tishka
        app.setActivationPolicy(.accessory)
        app.mainMenu = closing()
        withExtendedLifetime(tishka) { app.run() }
    }

    /// Nobody ever sees this menu. It is what makes ⌘W close a window of his.
    @MainActor private static func closing() -> NSMenu {
        let bar = NSMenu(), rows = NSMenu()
        rows.addItem(withTitle: tr("Close", "Закрыть"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        bar.addItem(withTitle: "", action: nil, keyEquivalent: "").submenu = rows
        return bar
    }
}
