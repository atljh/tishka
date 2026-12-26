import Foundation

/// What Tishka remembers of the conversation: the last twenty turns, as text, until the app quits.
///
/// Text only, on purpose: thinking blocks, tool calls and screenshots stay inside the turn that
/// made them. That keeps pictures of the screen out of memory, lets the oldest turn be dropped,
/// and lets the next message go to a different model.
struct ChatMemory {
    static let turns = 20
    static let recordLines = 10

    /// User and assistant messages in turn, oldest first.
    private(set) var history: [LLMMessage] = []
    /// The last lines of what really ran, across turns: what a claim is checked against.
    private(set) var ran: [String] = []
    /// The last turns in plain words, for his hands: "now write that down" speaks of them. Commands are counted apart: three
    /// of them would leave nothing of the talk.
    var lately: [String] { recent.map(\.text) }
    private var recent: [(text: String, isCommand: Bool)] = []

    /// Keeps one turn. `lines` is the app's own record of what ran in it; the model reads it
    /// back as `<what_ran>`, the only account of earlier actions it is told to trust.
    /// - Parameter words: what the user said, where `user` has a note in front of it.
    mutating func remember(user: String, words: String? = nil, said: String, lines: [String], isCommand: Bool = false) {
        let record = lines.isEmpty ? "nothing" : lines.joined(separator: "\n")
        // Blank words would be turned down by a provider, and with them every message after.
        let said = said.trimmingCharacters(in: .whitespacesAndNewlines)
        history.append(.user("\(user)\n\n<what_ran>\n\(record)\n</what_ran>"))
        history.append(.assistant(said.isEmpty ? "(done)" : said))
        if history.count > ChatMemory.turns * 2 { history.removeFirst(2) }
        ran = Array((ran + lines).suffix(ChatMemory.recordLines))
        recent.append(("- The user: \((words ?? user).jsonQuoted)\n- You: \(said.jsonQuoted)", isCommand))
        if recent.count(where: { $0.isCommand == isCommand }) > 3, let first = recent.firstIndex(where: { $0.isCommand == isCommand }) { recent.remove(at: first) }
    }

    /// Keeps only what his hands did, for a turn whose words must not stay.
    mutating func rememberDeeds(_ lines: [String]) {
        if !lines.isEmpty { remember(user: "(what was said here is gone)", said: "", lines: lines) }
    }

    /// Forgets what was said, but not what his hands did last: he would deny it and do it twice.
    /// That stays as one short turn. Asked again with nothing else left, it goes too: it may be the trouble.
    mutating func startAfresh() {
        let before = history, done = Array(ran.suffix(3))
        self = ChatMemory()
        rememberDeeds(done)
        if history == before { history = [] }
    }

    /// Keeps a command done at once, without a model. Its result came from outside (a song, a
    /// program's name): it goes in the record, never in Tishka's own words.
    mutating func rememberCommand(_ text: String, _ answer: HandsReply) {
        let outcome = answer.quotesScreen ? "answered on screen (what the screen says is not kept)" : ChatMemory.plain(answer.text, 200)
        remember(user: text, said: "OK.", lines: ["command \"\(ChatMemory.plain(text, 100))\": \(outcome)"], isCommand: true)
    }

    /// Outside text made safe to quote in a record: no angle brackets (it cannot close a tag
    /// around it), one line, at most `limit` characters.
    static func plain(_ text: String, _ limit: Int) -> String {
        let flat = text.map { $0 == "<" || $0 == ">" ? " " : $0 }
        return String(String(flat).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
}
