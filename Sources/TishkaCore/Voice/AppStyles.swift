import Foundation

/// The app the caret is in, as seen the moment the dictation key went down.
public struct FrontApp: Sendable, Equatable {
    public var bundleID: String?
    /// Its display name. The system localises it ("Почта"), which is why the bundle id is tried first.
    public var name: String?
    /// The focused window's title, read for browsers only: there the page decides how to write.
    public var windowTitle: String?

    public init(bundleID: String? = nil, name: String? = nil, windowTitle: String? = nil) {
        self.bundleID = bundleID; self.name = name; self.windowTitle = windowTitle
    }
}

/// The kind of writing an app wants.
public enum WritingStyle: String, Sendable, CaseIterable {
    case email, chat, markdownNotes, plainNotes, prompt, plain

    /// How to write for it, in the words the tidy prompt uses.
    public var clause: String {
        switch self {
        case .email: "an email: short paragraphs, with a greeting or a sign-off only when the speaker said one"
        case .chat: "a chat message: short and casual, with no greeting or sign-off unless the speaker said one"
        // These apps turn pasted Markdown into headings and bullets; the next group would show the symbols.
        case .markdownNotes: "notes: Markdown headings and bullet lists where the speaker listed things, with no greeting or sign-off"
        case .plainNotes: "notes in plain text, never Markdown (no #, * or - marks): a heading is a short line of its own and every listed thing gets its own line starting with \"• \", with no greeting or sign-off"
        case .prompt: "a prompt for an AI assistant: clear and direct, with a numbered or bulleted list where the speaker listed things"
        case .plain: "plain, well-punctuated sentences"
        }
    }
}

/// Which style an app gets. Data, so adding an app is adding a line.
public enum AppStyles {
    /// By bundle identifier, lower-cased: the same whatever language the system speaks.
    static let byBundleID: [String: WritingStyle] = [
        "com.apple.mail": .email, "com.microsoft.outlook": .email, "com.readdle.smartemail-mac": .email,
        "com.superhuman.electron": .email, "com.mimestream.mimestream": .email, "it.bloop.airmail2": .email,
        "notion.mail.id": .email,
        "com.tinyspeck.slackmacgap": .chat, "com.apple.mobilesms": .chat, "net.whatsapp.whatsapp": .chat,
        "ru.keepcoder.telegram": .chat, "org.telegram.desktop": .chat, "com.tdesktop.telegram": .chat,
        "com.hnc.discord": .chat, "com.microsoft.teams2": .chat, "com.microsoft.teams": .chat,
        "org.whispersystems.signal-desktop": .chat,
        "notion.id": .markdownNotes, "md.obsidian": .markdownNotes, "net.shinyfrog.bear": .markdownNotes,
        "com.lukilabs.lukiapp": .markdownNotes,
        "com.apple.notes": .plainNotes, "com.apple.iwork.pages": .plainNotes, "com.microsoft.word": .plainNotes,
        "com.anthropic.claudefordesktop": .prompt, "com.openai.chat": .prompt,
        "com.todesktop.230313mzl4w4u92": .prompt, "com.microsoft.vscode": .prompt, "com.vscodium": .prompt,
        "com.exafunction.windsurf": .prompt, "com.apple.dt.xcode": .prompt, "dev.zed.zed": .prompt,
        "com.apple.terminal": .prompt, "com.googlecode.iterm2": .prompt, "dev.warp.warp-stable": .prompt,
        "com.mitchellh.ghostty": .prompt, "net.kovidgoyal.kitty": .prompt, "org.alacritty": .prompt,
        "com.github.wez.wezterm": .prompt,
    ]

    /// By a whole word of the app's name, for apps not listed above; the first row that matches wins.
    /// Whole words, so "WordPress" is not Word and "Minecraft" is not Craft.
    static let byNameWord: [(style: WritingStyle, words: Set<String>)] = [
        (.email, ["mail", "outlook", "spark", "superhuman", "gmail", "airmail", "mimestream"]),
        (.chat, ["slack", "messages", "whatsapp", "telegram", "discord", "teams", "signal", "messenger"]),
        (.markdownNotes, ["notion", "obsidian", "bear", "craft"]),
        (.plainNotes, ["notes", "goodnotes", "pages", "word"]),
        (.prompt, ["claude", "chatgpt", "codex", "cursor", "code", "terminal", "iterm", "iterm2", "warp", "ghostty", "xcode", "zed"]),
    ]

    /// Here a line break runs the line before it.
    static let terminals: Set<String> = [
        "com.apple.terminal", "com.googlecode.iterm2", "dev.warp.warp-stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "org.alacritty", "com.github.wez.wezterm",
    ]

    static let browsers: Set<String> = [
        "com.apple.safari", "com.apple.safaritechnologypreview", "com.google.chrome", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.browser", "company.thebrowser.browser", "company.thebrowser.dia",
        "com.vivaldi.vivaldi", "com.operasoftware.opera", "com.kagi.kagimacos", "app.zen-browser.zen",
        "ru.yandex.desktop.yandex-browser",
    ]

    /// By a whole word of a browser window's title. Product names only: a page about "mail" or
    /// "code" is not a mailbox or an assistant.
    static let byPageWord: [(style: WritingStyle, words: Set<String>)] = [
        (.email, ["gmail", "outlook", "fastmail", "protonmail"]),
        (.chat, ["slack", "discord", "telegram", "whatsapp", "messenger"]),
        (.markdownNotes, ["notion"]),
        (.prompt, ["claude", "chatgpt", "gemini", "perplexity", "copilot"]),
    ]

    /// The shell reads a window's title only for these.
    public static func isBrowser(_ bundleID: String?) -> Bool {
        bundleID.map { browsers.contains($0.lowercased()) } ?? false
    }

    static func isTerminal(_ bundleID: String?) -> Bool { bundleID.map { terminals.contains($0.lowercased()) } ?? false }

    /// How to write for `app`: by its bundle id first, then by a word of its name; in a browser,
    /// by a word of the page's title. Plain sentences when nothing is known about it.
    public static func style(for app: FrontApp?) -> WritingStyle {
        guard let app else { return .plain }
        if isBrowser(app.bundleID) { return match(app.windowTitle, in: byPageWord) ?? .plain }
        if let id = app.bundleID?.lowercased(), let style = byBundleID[id] { return style }
        return match(app.name, in: byNameWord) ?? .plain
    }

    private static func match(_ text: String?, in table: [(style: WritingStyle, words: Set<String>)]) -> WritingStyle? {
        guard let text else { return nil }
        let words = Set(text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init))
        return table.first { !$0.words.isDisjoint(with: words) }?.style
    }
}
