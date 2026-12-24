import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// What happened so far. The model reads all of it; the quick check reads only fixed lines the app
/// builds itself (which tool, which element number, how many characters, the user's yes or no),
/// never a string the model chose, so its words cannot talk the check out of asking.
public struct HandsHistory: Sendable, Equatable {
    private struct Line: Sendable, Equatable { var text: String; var risk: String? }
    private var lines: [Line] = []
    public init() {}

    /// Something the model said: its first line only, and not for the quick check.
    public mutating func note(step: Int, _ text: String) {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        lines.append(Line(text: "\(step). (\(first.prefix(HandsLimits.noteCharacters)))", risk: nil))
    }

    public mutating func did(step: Int, _ line: String, risk: String) {
        lines.append(Line(text: "\(step). \(line)", risk: "\(step). \(risk)"))
    }

    public func forModel(_ count: Int = HandsLimits.historyLines) -> String {
        lines.suffix(count).map(\.text).joined(separator: "\n")
    }

    public func forQuickCheck(_ count: Int = HandsLimits.riskLines) -> String {
        lines.compactMap(\.risk).suffix(count).joined(separator: "\n")
    }
}

/// The text of one step, as the model reads it. None of it is shown to the user.
public enum HandsStepText {
    /// One line per element, its centre in px; a header whenever the window changes.
    public static func table(_ screen: HandsScreen, scale: Double) -> String {
        guard !screen.elements.isEmpty else { return "(none: this app shares no accessibility list, use the screenshot)" }
        var lines: [String] = []
        for (index, element) in screen.elements.enumerated() {
            if screen.windows.indices.contains(element.window), index == 0 || screen.elements[index - 1].window != element.window {
                let window = screen.windows[element.window]
                let title = window.title.isEmpty ? "" : " · \(window.title.jsonQuoted)"
                lines.append("\(index == 0 ? "" : "\n")== \(window.front ? "Front window" : "Other window"): \(window.app)\(title)")
            }
            let name = element.name.map { " \($0.jsonQuoted)" } ?? ""
            let value = element.value.map { " = \($0.jsonQuoted)" } ?? ""
            let x = Int((Double(element.frame.midX) / scale).rounded()), y = Int((Double(element.frame.midY) / scale).rounded())
            lines.append("#\(element.id) \(role(element.role))\(name)\(value) @\(x),\(y)")
        }
        return lines.joined(separator: "\n")
    }

    /// "AXTextField" as the model reads it: "textfield".
    static func role(_ role: String) -> String {
        (role.hasPrefix("AX") ? String(role.dropFirst(2)) : role).lowercased()
    }

    /// The six paragraphs of a step. `screen` is the screenshot's size in px.
    public static func block(task: String, plan: String, history: HandsHistory, app: String, screen: CGSize, table: String, screenshot: Bool) -> String {
        let done = history.forModel()
        return [
            "Task: \(task)",
            "Your plan:\n\(plan.isEmpty ? "(none yet: make one this step)" : plan)",
            "Done so far:\n\(done.isEmpty ? "(nothing yet)" : done)",
            "Front app: \(app). Screen: \(Int(screen.width))x\(Int(screen.height)) pixels.",
            "Windows and their elements:\n\(table)",
            screenshot ? "Screenshot:" : "No screenshot this step.",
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
    /// - Parameters:
    ///   - tool: nil for a tool that is not ours.
    ///   - allowed: the user's answer, for `ask_user`.
    public static func riskLine(tool: String?, action: HandsAction?, failed: Bool, allowed: Bool? = nil) -> String {
        if case .ask = action { return "asked the user to allow an action: \(allowed == true ? "allowed" : "said no")" }
        var line = tool ?? "an unknown tool"
        switch action {
        case .pressElement(let id): line += " #\(id)"
        case .typeInto(let id, let text): line += " #\(id) (\(text.count) characters)"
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
