import Foundation

/// One action in plain words, for the working view and for the record of what was done.
public enum HandsDoing {
    /// - Parameters:
    ///   - element: what a `press_element` or `type_into` lands on, when it is in the list.
    ///   - window: the title of its window. That is what a text without a name is called, and not by the words that it begins with.
    public static func phrase(_ action: HandsAction, element: HandsElement? = nil, window: String = "") -> String {
        // What is on a page or in a title may hold a key.
        let onto = element.map { ($0.name ?? ($0.isField && !window.isEmpty ? window : $0.label)).map { HookText.line($0).clipped(60).named } ?? HandsStepText.role($0.role) }
        switch action {
        case .pressElement:
            return onto.map { tr("Pressing \($0)", "Нажимаю \($0)") } ?? tr("Pressing", "Нажимаю")
        case .typeInto(_, let text, _), .type(let text):
            let typing = tr("Typing “\(short(text))”", "Печатаю «\(short(text))»")
            return onto.map { tr("\(typing) into \($0)", "\(typing) в \($0)") } ?? typing
        case .key(let combo, _), .holdKey(let combo, _): return tr("Pressing \(combo.shown)", "Нажимаю \(combo.shown)")
        case .open(let target):
            if let words = InstantCommand.sought(target) { return tr("Searching for “\(short(words))”", "Ищу «\(short(words))»") }
            return tr("Opening \(short(target, 60))", "Открываю \(short(target, 60))")
        case .quitApp(let app): return tr("Quitting \(app)", "Закрываю \(app)")
        case .scroll(_, let direction, _, _):
            switch direction {
            case .up: return tr("Scrolling up", "Прокручиваю вверх")
            case .down: return tr("Scrolling down", "Прокручиваю вниз")
            case .left: return tr("Scrolling left", "Прокручиваю влево")
            case .right: return tr("Scrolling right", "Прокручиваю вправо")
            }
        case .ask: return tr("Waiting for you", "Жду вашего ответа")
        case .screenshot, .zoom: return tr("Looking closer", "Присматриваюсь")
        case .wait: return tr("Waiting for the screen", "Жду, пока экран обновится")
        case .drag: return tr("Dragging", "Перетаскиваю")
        case .click: return tr("Clicking", "Щёлкаю")
        case .plan: return tr("Planning", "Составляю план")
        case .done: return tr("Done", "Готово")
        case .move: return tr("Working", "Работаю")
        case .show(_, let text, _): return text
        case .chess: return tr("Thinking about the move", "Думаю над ходом")
        }
    }

    /// Typed text in the working view: its start only, on one line. His breaks are seen: without them the model that reads
    /// the record took three entries of a list for one.
    private static func short(_ text: String, _ limit: Int = 30) -> String {
        text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).joined(separator: " ⏎ ").oneLine.clipped(limit)
    }
}
