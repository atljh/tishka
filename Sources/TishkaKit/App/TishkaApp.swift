import AppKit
import TishkaCore

/// Entry point of the Mac side. `tishka` with no arguments is the app; with a command it is a small CLI.
public enum TishkaApp {
    @MainActor public static func main() {
        let settings = SettingsStore()
        L10n.language = L10n.resolve(settings.value.language)
        if let status = CLI.run(Array(CommandLine.arguments.dropFirst()), extra: ["icon": AppIcon.run]) { exit(status) }
        if EventServer.ping() {   // somebody already answers on the socket: two islands would fight over one notch
            print(tr("\(AppInfo.name) is already running.", "\(AppInfo.name) уже запущен."))
            exit(0)
        }
        let app = NSApplication.shared
        let tishka = Tishka(settings: settings)   // the app does not keep its delegate alive
        app.delegate = tishka
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(tishka) { app.run() }
    }
}
