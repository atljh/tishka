import AppKit
import TishkaCore

/// The clicks the shell answers by itself: they need nothing but the system and the settings.
/// The wiring hands every menu action here first and deals with the ones this returns false for.
public enum AppShell {
    /// Does what `action` asks if it is one of the shell's own: a setting, launch at login, the keys file,
    /// a permission, a web page, the problem report, the log. Returns false for everything else.
    @MainActor @discardableResult
    public static func perform(_ action: MenuAction, settings: SettingsStore) -> Bool {
        switch action {
        case .setting(let change):
            // `tr` reads one global, so the next menu and the next bubble are in the new language without a restart.
            // It changes before the settings' observers are told: what they redraw must already be in it.
            if case .language(let id) = change { L10n.language = L10n.resolve(id) }
            settings.update { change.apply(to: &$0) }
        case .launchAtLogin(let on):
            let now = LoginItem.set(on)
            if now != .unavailable { settings.update { $0.launchAtLogin = now != .off } }
        case .openKeys:
            do { KeysFile.open(try KeysFile.ensure()) } catch { Log.error("keys file: \(error.localizedDescription)") }
        case .allow(let permission):
            Task { await Permissions.allow(permission) }
        case .open(let link): open(link)
        case .reportProblem:
            if let form = reportURL() { NSWorkspace.shared.open(form) }
        case .showLog: showLog()
        default: return false
        }
        return true
    }

    /// Opens a web page in the default browser, and nothing else: a link out of a calendar event or a
    /// pull request must not be able to open a file or start an app. Returns whether it was opened.
    @MainActor @discardableResult
    public static func open(_ link: String) -> Bool {
        guard let page = webURL(link) else { return false }
        return NSWorkspace.shared.open(page)
    }

    /// Opens the log in the app macOS keeps for logs. There is nothing to open before the first line was written.
    @MainActor @discardableResult
    public static func showLog(_ file: URL = Paths.log) -> Bool {
        Log.flush()
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        return NSWorkspace.shared.open(file)
    }

    /// What `MenuAction.reopen` asks for, less the leaving: arranges for Tishka to start again once this
    /// process has gone. Quit right after it: if this process is still here ten seconds later the
    /// arrangement lapses, so that a quit which was called off cannot turn into a start out of the blue hours later.
    /// - Returns: whether the new start is arranged.
    @discardableResult
    public static func reopenAfterQuit() -> Bool {
        var bundle = Bundle.main.bundleURL
        if !FileManager.default.fileExists(atPath: bundle.path) {
            // Moved while he ran, to Applications most likely. `Bundle` does not follow; the kernel does, on the same disk.
            var place = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
            guard proc_pidpath(getpid(), &place, UInt32(place.count)) > 0 else { return false }
            bundle = URL(fileURLWithPath: String(cString: place)).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        }
        let start = startCommand(bundle: bundle, executable: Bundle.main.executablePath ?? CommandLine.arguments[0])
        do {
            try successor(to: ProcessInfo.processInfo.processIdentifier, start: start).run()
            return true
        } catch {
            Log.error("reopen: \(error.localizedDescription)")
            return false
        }
    }

    /// What starts this app again. A bundle is opened the way a user opens it, so the new copy is an app
    /// launched by macOS and not a child of this one. Run from a build folder there is only the binary.
    static func startCommand(bundle: URL, executable: String) -> [String] {
        bundle.pathExtension == "app" ? ["/usr/bin/open", "-n", bundle.path] : [executable]
    }

    /// A shell that waits for the process `pid` to end and then runs `command`. It looks five times a
    /// second, and gives up when the process is still there after `tries` waits.
    // ponytail: looks instead of being told. The exit of a process is an event only to a program that asks the
    // kernel for it, which would be a second binary to ship; a few looks during one quit cost nothing.
    static func successor(to pid: Int32, start command: [String], tries: Int = 50) -> Process {
        let waiter = Process()
        waiter.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Everything the script works on arrives as an argument, never as script text: no path can be read as shell.
        waiter.arguments = ["-c", #"n=0; while kill -0 "$0" 2>/dev/null; do [ "$n" -ge "$1" ] && exit 1; n=$((n+1)); /bin/sleep 0.2; done; shift; exec "$@""#,
                            String(pid), String(tries)] + command
        return waiter
    }

    static func webURL(_ link: String) -> URL? {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return nil }
        return url
    }

    /// The new-issue form with two fields filled in: Tishka's version and the macOS version as About
    /// This Mac shows it (not the kernel's). Nothing about the person or the Mac goes into the link.
    static func reportURL(version: String = AppInfo.version,
                          system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion) -> URL? {
        var macOS = "macOS \(system.majorVersion).\(system.minorVersion)"
        if system.patchVersion > 0 { macOS += ".\(system.patchVersion)" }
        var form = URLComponents(string: AppInfo.repoURL + "/issues/new")
        form?.queryItems = [URLQueryItem(name: "template", value: "bug_report.yml"), URLQueryItem(name: "version", value: version),
                            URLQueryItem(name: "macos", value: macOS)]
        return form?.url
    }
}

extension MenuState {
    /// The settings, and what the shell can read from the system by itself at this moment: the permissions,
    /// the login item, the displays. The wiring fills in what the other features know.
    @MainActor public init(reading settings: Settings) {
        self.init()
        self.settings = settings
        // ponytail: every permission is asked about at each opening (7 ms measured). Keep the answers between openings if that ever shows.
        for permission in Permission.allCases { permissions[permission] = Permissions.read(permission) }
        loginItem = LoginItem.status
        displayCount = NSScreen.screens.count
        hasBuiltInDisplay = NSScreen.screens.contains { screen in
            (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID).map { CGDisplayIsBuiltin($0) != 0 } ?? false
        }
    }
}
