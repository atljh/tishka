import Foundation

/// The names that would change if the project were renamed. Nothing else spells them out.
public enum AppInfo {
    public static let name = "Tishka"
    public static let bundleID = "app.tishka.Tishka"
    public static let version = "0.1.0"
    /// A shell comment that tags our hook commands, so uninstalling removes only ours.
    public static let hookMarker = "#tishka"
    /// Headers our hook command sends: the bundle id of the app the session runs in, and `$TERM_PROGRAM` for when there is none.
    public static let appHeader = "X-Tishka-App"
    public static let termHeader = "X-Tishka-Term"
    public static let repoURL = "https://github.com/atljh/tishka"
}
