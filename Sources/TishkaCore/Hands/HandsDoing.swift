import Foundation

/// One action in plain words, for the working view and for the record of what was done.
public enum HandsDoing {
    /// - Parameter element: what a `press_element` or `type_into` lands on, when it is in the list.
    public static func phrase(_ action: HandsAction, element: HandsElement? = nil) -> String {
        let onto = element.map { $0.name.map { tr("“\($0)”", "«\($0)»") } ?? HandsStepText.role($0.role) }
        switch action {
        case .pressElement:
            return onto.map { tr("Pressing \($0)", "Нажимаю \($0)") } ?? tr("Pressing", "Нажимаю")
        case .typeInto(_, let text):
            let typing = tr("Typing “\(short(text))”", "Печатаю «\(short(text))»")
            return onto.map { tr("\(typing) into \($0)", "\(typing) в \($0)") } ?? typing
        case .type(let text): return tr("Typing “\(short(text))”", "Печатаю «\(short(text))»")
        case .key(_, let written, _), .holdKey(_, let written, _): return tr("Pressing \(written)", "Нажимаю \(written)")
        case .open(let target): return tr("Opening \(short(target, 60))", "Открываю \(short(target, 60))")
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
        case .move: return tr("Working", "Работаю")
        }
    }

    /// Typed text in the working view: its start only, on one line.
    private static func short(_ text: String, _ limit: Int = 30) -> String { text.oneLine.clipped(limit) }

    static func lowerFirst(_ text: String) -> String { text.prefix(1).lowercased() + text.dropFirst() }
}
