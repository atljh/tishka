import Foundation

/// The same key twice in quick succession: Esc, Esc stops a task.
public struct DoublePress: Sendable, Equatable {
    public static let window: TimeInterval = 0.6
    private var last: TimeInterval?
    public init() {}

    /// Feed it the time of each press. True on the second of two presses at most 0.6 s apart;
    /// a third press starts a new pair.
    public mutating func press(at time: TimeInterval) -> Bool {
        if let last, time - last <= Self.window, time >= last {
            self.last = nil
            return true
        }
        last = time
        return false
    }
}

public enum TypingRules {
    /// A line of text as the keyboard events that carry it: at most `units` UTF-16 units each, and
    /// never part of a character (an emoji split in two types as two question marks).
    /// - Parameter intoText: whether a text takes them. Anything else, the Calculator say, takes a letter as a key and
    ///   hears only the first of several in one event.
    public static func chunks(_ line: String, units: Int = 16, intoText: Bool = true) -> [String] {
        guard intoText else { return line.map(String.init) }
        var chunks: [String] = []
        var current = ""
        var size = 0
        for character in line {
            let width = character.utf16.count
            if size + width > units, !current.isEmpty {
                chunks.append(current)
                current = ""
                size = 0
            }
            current.append(character)
            size += width
        }
        if !current.isEmpty { chunks.append(current) }
        return chunks
    }

    /// What the bubble beside the drop shows of a long text: its end.
    public static func bubble(_ text: String, limit: Int = 700) -> String {
        text.count > limit ? "…" + text.suffix(limit) : text
    }
}
