import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What happened so far. The model reads all of it; the quick check reads only fixed lines the app
/// builds itself (which tool, which element number, how many characters), never a string the model
/// chose and never the answer to the model's own question, so neither can talk the check out of asking.
public struct HandsHistory: Sendable, Equatable {
    private struct Line: Sendable, Equatable { var text: String; var risk: String? }
    private var lines: [Line] = []
    public init() {}

    /// Something the model said: its first line only, and not for the quick check.
    public mutating func note(step: Int, _ text: String) {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        lines.append(Line(text: "\(step). (\(first.prefix(HandsLimits.noteCharacters)))", risk: nil))
    }

    /// - Parameter risk: the same as the quick check may read it; nil: it hears nothing of this.
    public mutating func did(step: Int, _ line: String, risk: String?) {
        lines.append(Line(text: "\(step). \(line)", risk: risk.map { "\(step). \($0)" }))
    }

    public var forModel: String { lines.suffix(HandsLimits.historyLines).map(\.text).joined(separator: "\n") }
    public var forQuickCheck: String { lines.compactMap(\.risk).suffix(HandsLimits.riskLines).joined(separator: "\n") }
}

/// The text of one step, as the model reads it. None of it is shown to the user.
public enum HandsStepText {
    /// One line per element, its centre in px; a header whenever the window changes.
    public static func table(_ screen: HandsScreen, scale: Double) -> String {
        let unseen = screen.unseen == 0 ? nil : "(its windows on another display, which you cannot see: \(screen.unseen). If it may be there, say so)"
        // What is typed into an app that hangs may arrive minutes later, and he would type it again and again.
        if screen.silent { return "(none: the app does not answer. It may still be starting, or it hangs: wait a few seconds once, and press and type nothing. If it still does not answer, stop and tell the user)" }
        guard !screen.elements.isEmpty else {
            return unseen ?? (screen.windowless ? "(none: the app has no window open)" : "(none: this app shares no accessibility list, use the screenshot)")
        }
        var lines: [String] = []
        for (index, element) in screen.elements.enumerated() {
            if screen.windows.indices.contains(element.window), index == 0 || screen.elements[index - 1].window != element.window {
                let window = screen.windows[element.window]
                let title = window.title.isEmpty ? "" : " · \(window.title.jsonQuoted)"
                let kind = window.menuBar ? "Menu bar" : window.front ? "Front window" : "Other window"
                lines.append("\(index == 0 ? "" : "\n")== \(kind): \(window.app)\(title)")
            }
            let name = element.name.map { " \($0.jsonQuoted)" } ?? element.subrole.map { " (\(role($0)))" } ?? ""   // a window's "closebutton"
            let value = element.value.map { " = \($0.jsonQuoted)" } ?? ""
            let x = Int((Double(element.frame.midX) / scale).rounded()), y = Int((Double(element.frame.midY) / scale).rounded())
            lines.append("#\(element.id) \(role(element.role))\(name)\(value) @\(x),\(y)")
        }
        if let unseen { lines.append("\n" + unseen) }
        return lines.joined(separator: "\n")
    }

    /// "AXTextField" as the model reads it: "textfield".
    static func role(_ role: String) -> String {
        (role.hasPrefix("AX") ? String(role.dropFirst(2)) : role).lowercased()
    }

    /// An element in the record of what was done. By its name: the next list has other numbers.
    static func named(_ element: HandsElement) -> String { "\(role(element.role)) \(element.label?.clipped(80).jsonQuoted ?? "#\(element.id)")" }

    /// The six paragraphs of a step. `screen` is the screenshot's size in px, `added` what the user has said since the task began.
    /// - Parameters:
    ///   - asked: the user's own words. The task is the chat model's, which may have put it into another language.
    ///   - before: what was said last in the chat, when nobody has put the task into words of its own.
    public static func block(task: String, asked: String = "", before: String = "", added: [String] = [], plan: String, history: HandsHistory, app: String, screen: CGSize,
                             time: String = "", table: String, screenshot: Bool) -> String {
        let done = history.forModel, words = asked.trimmingCharacters(in: .whitespacesAndNewlines)
        var wish = "Task: \(task)"
        if !words.isEmpty, words != task { wish += "\nThe user's own words: \(words.clipped(2000).jsonQuoted)" }
        if !added.isEmpty { wish += "\nSince then the user has said, newest last:" }
        for said in added { wish += "\n- " + said.jsonQuoted }
        if !before.isEmpty { wish += "\n\nSaid before the task, oldest first. All of it is done with: it only tells what the task may speak of.\n" + before }
        return [
            wish,
            "Your plan:\n\(plan.isEmpty ? "(none yet)" : plan)",
            "Done so far:\n\(done.isEmpty ? "(nothing yet)" : done)",
            "Front app: \(app). Screen: \(Int(screen.width))x\(Int(screen.height)) pixels." + (time.isEmpty ? "" : " \(time)."),
            "Windows and their elements:\n\(table)",
            screenshot ? "Screenshot, with the screen at its top left (the black beyond it is not the screen):" : "No screenshot this step.",
        ].joined(separator: "\n\n")
    }

    /// Text beside the tool calls of a reply. "Plan: ..." replaces the plan up to its first blank
    /// line and what follows is the status sentence; anything else is the status sentence itself.
    public static func plan(in text: String) -> (plan: String, status: String)? {
        guard let groups = planPattern.groups(text), let plan = groups[1] else { return nil }
        return (plan.trimmingCharacters(in: .whitespacesAndNewlines), (groups[2] ?? "").trimmingCharacters(in: .whitespacesAndNewlines))
    }
    private static let planPattern = HandsPattern(#"^Plan:\s*([\s\S]*?)(?:\n\s*\n([\s\S]*))?$"#)

    /// One action as a fixed line for the quick check: no text from the model.
    /// - Parameter tool: nil for a tool that is not ours.
    public static func riskLine(tool: String?, action: HandsAction?, failed: Bool) -> String {
        var line = tool ?? "an unknown tool"
        switch action {
        case .pressElement(let id): line += " #\(id)"
        case .typeInto(let id, let text, _): line += " #\(id) (\(text.count) characters)"
        case .type(let text): line += " (\(text.count) characters)"
        default: break
        }
        return "\(line): \(failed ? "failed" : "ok")"
    }
}

/// When a task is going nowhere: the same step over and over, or two steps taking turns.
public struct CircleDetector: Sendable, Equatable {
    private var recent: [String] = []
    public init() {}

    /// Feed it what each step did. True on the fourth identical step in a row, or once two
    /// different steps have alternated three times (A B A B A B).
    public mutating func add(_ step: String) -> Bool {
        recent.append(step)
        if recent.count > 6 { recent.removeFirst() }
        let last = recent.suffix(4)
        if last.count == 4, Set(last).count == 1 { return true }
        guard recent.count == 6, recent[0] != recent[1] else { return false }
        return recent[2] == recent[0] && recent[4] == recent[0] && recent[3] == recent[1] && recent[5] == recent[1]
    }
}
