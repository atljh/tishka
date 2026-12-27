import Foundation

/// Every file Tishka reads or writes outside its own bundle.
public enum Paths {
    private static var env: [String: String] { ProcessInfo.processInfo.environment }
    private static var userHome: URL { FileManager.default.homeDirectoryForCurrentUser }

    /// `~/.tishka`, or `$TISHKA_HOME` (tests and second instances point this somewhere else).
    public static var home: URL {
        if let custom = env["TISHKA_HOME"], !custom.isEmpty { return URL(fileURLWithPath: custom, isDirectory: true) }
        return userHome.appendingPathComponent(".tishka", isDirectory: true)
    }
    /// The Unix socket Claude Code's hooks post to. A socket, not a port: nothing to collide with,
    /// and a web page cannot reach it.
    public static var socket: URL { home.appendingPathComponent("hook.sock") }
    /// The same without a `$TISHKA_HOME`.
    static var usualSocket: URL { userHome.appendingPathComponent(".tishka/hook.sock") }
    public static var settings: URL { home.appendingPathComponent("settings.json") }
    /// API keys, one `NAME=value` per line.
    public static var keys: URL { home.appendingPathComponent(".env") }
    public static var log: URL { home.appendingPathComponent("tishka.log") }
    /// Session tiles kept across restarts: what finished while Tishka was closed still waits for you.
    public static var state: URL { home.appendingPathComponent("state.json") }
    /// What the ambient features remember between launches: the day of the last disk warning and the like.
    public static var ambient: URL { home.appendingPathComponent("ambient.json") }
    /// His personality, and who you are: free text added to the chat prompt.
    public static var soul: URL { home.appendingPathComponent("soul.md") }
    public static var me: URL { home.appendingPathComponent("me.md") }

    /// `~/.claude`, or `$CLAUDE_CONFIG_DIR`: Claude Code's own.
    public static var claudeFolder: URL {
        env["CLAUDE_CONFIG_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? userHome.appendingPathComponent(".claude", isDirectory: true)
    }
    /// Its user settings.
    public static var claudeUserSettings: URL { claudeFolder.appendingPathComponent("settings.json") }
    /// Where an organization's settings for it live; only ever read, for what they say about hooks.
    #if os(macOS)
    public static let claudeManagedSettings: URL? = URL(fileURLWithPath: "/Library/Application Support/ClaudeCode/managed-settings.json")
    #elseif os(Linux)
    public static let claudeManagedSettings: URL? = URL(fileURLWithPath: "/etc/claude-code/managed-settings.json")
    #elseif os(Windows)
    public static let claudeManagedSettings: URL? =
        URL(fileURLWithPath: env["ProgramFiles"] ?? "C:\\Program Files", isDirectory: true).appendingPathComponent("ClaudeCode/managed-settings.json")
    #else
    public static let claudeManagedSettings: URL? = nil
    #endif

    /// A path as people write it, and without the account's name: `~` for the home folder.
    public static func shown(_ path: String) -> String {
        path.hasPrefix(userHome.path + "/") ? "~" + path.dropFirst(userHome.path.count) : path
    }
}
