import AppKit
import TishkaCore

/// Bringing another app to the front: the terminal a coding session runs in, the app Tishka's last task ended in.
/// Only an app that is running is brought forward. Nothing is ever launched from here.
public enum AppFocus {
    /// Brings the app of a coding session forward.
    /// - Parameters:
    ///   - bundleID: what the session's hook saw in `$__CFBundleIdentifier`. The island hands over one
    ///     string that is either this or a terminal name, so a terminal name is understood here too.
    ///   - term: the session's `$TERM_PROGRAM`, tried when the bundle id finds no running app.
    /// - Returns: whether an app was found and asked to come forward.
    @MainActor @discardableResult
    public static func activate(bundleID: String?, term: String?) -> Bool {
        for id in candidates(bundleID: bundleID, term: term) {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: id).first(where: { !$0.isTerminated }) {
                return bringForward(app)
            }
        }
        return false
    }

    /// Brings a running app forward by the name it shows in the Dock.
    @MainActor @discardableResult
    public static func activate(appNamed name: String) -> Bool {
        guard !name.isEmpty, let app = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && !$0.isTerminated && $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }) else { return false }
        return bringForward(app)
    }

    /// Since macOS 14 an app in the background may only ask to be let forward, and Tishka is never in front:
    /// his panel does not take focus. Opening an app that already runs is what a click on its Dock icon
    /// does, and it needs nobody's leave. A minimised window comes back with it.
    @MainActor private static func bringForward(_ app: NSRunningApplication) -> Bool {
        guard let place = app.bundleURL else { return app.activate() }
        NSWorkspace.shared.openApplication(at: place, configuration: NSWorkspace.OpenConfiguration())
        return true
    }

    /// The bundle ids to try, the likeliest first: the session's own app, then what its terminal name stands for.
    static func candidates(bundleID: String?, term: String?) -> [String] {
        // A name the table knows is a terminal's name for itself, even where it could pass for a bundle id ("iTerm.app").
        let own = [bundleID ?? ""].filter { isBundleID($0) && !TerminalApps.knows($0) }
        var ids: [String] = []
        for id in own + TerminalApps.bundleIDs(for: bundleID) + TerminalApps.bundleIDs(for: term) where !ids.contains(id) { ids.append(id) }
        return ids
    }

    /// The value arrives in a header that any local process can send. Only what a bundle id is made of
    /// gets as far as the system: ASCII letters, digits, dots and hyphens, 3 to 100 of them, not starting with a dot or a hyphen.
    static func isBundleID(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        func alphanumeric(_ scalar: Unicode.Scalar) -> Bool {
            ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
        }
        guard (3...100).contains(scalars.count), let first = scalars.first, alphanumeric(first) else { return false }
        return scalars.allSatisfy { alphanumeric($0) || $0 == "." || $0 == "-" }
    }
}
