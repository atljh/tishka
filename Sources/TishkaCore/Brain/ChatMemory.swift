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

    /// Keeps one turn. `lines` is the app's own record of what ran in it; the model reads it
    /// back as `<what_ran>`, the only account of earlier actions it is told to trust.
    mutating func remember(user: String, said: String, lines: [String]) {
        let record = lines.isEmpty ? "nothing" : lines.joined(separator: "\n")
        history.append(.user("\(user)\n\n<what_ran>\n\(record)\n</what_ran>"))
        history.append(.assistant(said.isEmpty ? "(done)" : said))
        if history.count > ChatMemory.turns * 2 { history.removeFirst(2) }
        note(lines)
    }

    /// Keeps only the record of what ran: for a turn whose words are not kept.
    mutating func note(_ lines: [String]) {
        ran = Array((ran + lines).suffix(ChatMemory.recordLines))
    }

    /// Keeps a command done at once, without a model. Its result came from outside (a song, a
    /// program's name): it goes in the record, never in Tishka's own words.
    mutating func rememberCommand(_ text: String, result: String) {
        // What a code on the screen said stays out of what a model is sent.
        let code = text.lowercased().split { !$0.isLetter && !$0.isNumber }.contains {
            $0 == "qr" || $0.hasPrefix("qrcode") || $0.hasPrefix("barcode") || $0.hasPrefix("штрих") || $0.hasPrefix("куар")
        }
        let outcome = code ? "answered on screen (what the code says is not kept)" : ChatMemory.plain(result, 200)
        remember(user: text, said: "OK.", lines: ["command \"\(ChatMemory.plain(text, 100))\": \(outcome)"])
    }

    /// Outside text made safe to quote in a record: no angle brackets (it cannot close a tag
    /// around it), one line, at most `limit` characters.
    static func plain(_ text: String, _ limit: Int) -> String {
        let flat = text.map { $0 == "<" || $0 == ">" ? " " : $0 }
        return String(String(flat).split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(limit))
    }
}
