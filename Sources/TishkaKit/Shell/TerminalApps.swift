import Foundation

/// What terminals and editors call themselves in `$TERM_PROGRAM`, and the apps behind those names.
/// Used for a session whose hook could not name the app it runs in.
enum TerminalApps {
    /// Lowercased name to bundle ids, the likeliest first.
    static let table: [String: [String]] = [
        "apple_terminal": ["com.apple.Terminal"],
        "iterm.app": ["com.googlecode.iterm2"],
        // VS Code and the editors built from it all say "vscode": whichever of them is running is the one.
        "vscode": ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
                   "com.exafunction.windsurf", "com.vscodium"],
        "cursor": ["com.todesktop.230313mzl4w4u92"],
        "windsurf": ["com.exafunction.windsurf"],
        "warpterminal": ["dev.warp.Warp-Stable"],
        "ghostty": ["com.mitchellh.ghostty"],
        "wezterm": ["com.github.wez.wezterm"],
        "kitty": ["net.kovidgoyal.kitty"],
        "hyper": ["co.zeit.hyper"],
        "zed": ["dev.zed.Zed", "dev.zed.Zed-Preview"],
        "alacritty": ["org.alacritty"],
        "tabby": ["org.tabby"],
        "rio": ["com.raphaelamorim.rio"],
        // tmux runs inside some terminal and does not say which: better no jump than a wrong one.
        "tmux": [],
    ]

    static func bundleIDs(for term: String?) -> [String] { table[key(term)] ?? [] }

    /// Whether this is a name from the table, including the ones that name no app.
    static func knows(_ term: String?) -> Bool { table[key(term)] != nil }

    private static func key(_ term: String?) -> String {
        (term ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
