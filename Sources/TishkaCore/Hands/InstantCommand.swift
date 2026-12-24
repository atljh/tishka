import Foundation

/// Requests the hands carry out at once, with no model: "open Safari", "quit Notes", "scroll down",
/// "next tab", "press cmd+t", and the same in Russian.
public enum InstantCommand: Sendable, Equatable {
    case quit(String)
    case open(String)
    case scroll(ScrollDirection, amount: Int)
    /// A combo as `KeyCombo.parse` reads it.
    case key(String)

    /// nil: not one of them. A sentence that only begins like one ("open Calendar and move standup
    /// to 3") is left to the model, and so is "press ok", which names no key.
    public static func match(_ text: String) -> InstantCommand? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = t.last, last == "." || last == "!" { t.removeLast() }
        t = t.trimmingCharacters(in: .whitespaces)

        if let app = quit.group(1, in: t) ?? quitRU.group(1, in: t), !quitStops.matches(app) {
            return .quit(app)
        }
        if let target = open.group(1, in: t) ?? openRU.group(1, in: t), !openStops.matches(target) {
            return .open(tail.group(1, in: target) ?? target)
        }
        if let m = scroll.groups(t), let way = m[1] {
            return .scroll(way.lowercased() == "up" ? .up : .down, amount: m[2] == nil ? 6 : 2)
        }
        if let m = scrollRU.groups(t), let way = m[2] {
            return .scroll(way.lowercased() == "вверх" ? .up : .down, amount: m[1] == nil && m[3] == nil ? 6 : 2)
        }
        if nextTab.matches(t) { return .key("ctrl+Tab") }
        if previousTab.matches(t) { return .key("ctrl+shift+Tab") }
        if let written = press.group(1, in: t) {
            let combo = written.replacingOccurrences(of: "command", with: "cmd", options: .caseInsensitive)
            // "press ok", "press send": a word, not a key. The model can work out what was meant.
            guard let parsed = try? KeyCombo.parse(combo), parsed.key != nil else { return nil }
            return .key(combo)
        }
        return nil
    }

    private static let quit = HandsPattern(#"^(?:close|quit|exit)\s+(?:the\s+)?(.+?)(?:\s+app)?$"#)
    private static let quitRU = HandsPattern(#"^(?:закрой|закрыть|выйди из|выйти из|заверши|завершить)\s+(?:приложение\s+|программу\s+)?(.+)$"#)
    private static let quitStops = HandsPattern(#"\b(and|then|to|in|with|tab|window|и|затем|потом|в|с|на|вкладк[уаи]|окн[оа])\b"#)
    private static let open = HandsPattern(#"^(?:open|launch|start)\s+(?:the\s+)?(.+)$"#)
    private static let openRU = HandsPattern(#"^(?:открой|открыть|запусти|запустить)\s+(?:приложение\s+|программу\s+|папку\s+)?(.+)$"#)
    private static let openStops = HandsPattern(#"\b(and|then|to|in|with|и|затем|потом|в|с|на|для)\b"#)
    /// "the Calculator app" is Calculator, "the Downloads folder" is Downloads.
    private static let tail = HandsPattern(#"^(.+?)\s+(?:app|folder)$"#)
    private static let scroll = HandsPattern(#"^scroll (up|down)( a (?:bit|little))?$"#)
    private static let scrollRU = HandsPattern(
        #"^(?:прокрути|пролистай|листай)(\s+(?:немного|чуть-чуть|чуть))?\s+(вверх|вниз)(\s+(?:немного|чуть-чуть|чуть))?$"#)
    private static let nextTab = HandsPattern(#"^(?:next tab|следующая вкладка|(?:на )?следующую вкладку)$"#)
    private static let previousTab = HandsPattern(#"^(?:previous tab|предыдущая вкладка|(?:на )?предыдущую вкладку)$"#)
    private static let press = HandsPattern(#"^(?:press|нажми|нажать)\s+((?:(?:cmd|command|ctrl|control|alt|option|shift)\+)*[a-z0-9]+)$"#)
}
