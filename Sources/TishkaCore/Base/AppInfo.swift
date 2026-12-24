import Foundation

/// The names that would change if the project were renamed. Nothing else spells them out.
public enum AppInfo {
    public static let name = "Tishka"
    public static let bundleID = "app.tishka.Tishka"
    public static let version = "0.1.0"
    /// Where Claude Code's hooks post to. "NOCH" on a phone keypad.
    public static let defaultPort = 6624
    /// A shell comment that tags our hook commands, so uninstalling removes only ours.
    public static let hookMarker = "#tishka"
    /// The header our hook command sends: the bundle id of the app the session runs in.
    public static let appHeader = "X-Tishka-App"
    public static let repoURL = "https://github.com/atljh/tishka"
}
