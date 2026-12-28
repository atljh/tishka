import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Everything the model can ask the hands to do, after validation. Points and rectangles are pt: the model's pixels end
/// where they are read, so the point that is judged is the point that is pressed.
public enum HandsAction: Sendable, Equatable {
    /// Write or replace the plan. Nothing happens on the Mac.
    case plan(String)
    /// The model's own "may I?", right before something consequential.
    case ask(String)
    /// The task is over with what came before it in the same reply; the last word on it.
    case done(String)
    case pressElement(Int)
    case typeInto(element: Int, text: String, place: TextPlace = .end)
    case open(String)
    case quitApp(String)
    case click(at: CGPoint, button: MouseButton, count: Int, modifiers: KeyModifiers)
    case move(to: CGPoint)
    case drag(from: CGPoint, to: CGPoint, modifiers: KeyModifiers)
    /// `at` nil: where the pointer is (only an instant command says that; the model always names a point).
    case scroll(at: CGPoint?, direction: ScrollDirection, amount: Int, modifiers: KeyModifiers)
    case type(String)
    case key(KeyCombo, repeats: Int)
    case holdKey(KeyCombo, seconds: Double)
    case screenshot
    case zoom(CGRect)
    case wait(Double)
    /// Shows the user where to press, and what to do there. Only for a task that shows; `last`: nothing follows.
    case show(HandsSpot, text: String, last: Bool)
    /// Finds the best move in the position on the board, and shows it or, in a task that acts, plays it.
    case chess(ChessBoard)

    /// Changes nothing on the Mac, so it is never recorded as something he did.
    public var isLook: Bool {
        switch self {
        case .plan, .ask, .done, .screenshot, .zoom, .wait, .move, .show: true
        default: false
        }
    }

    /// Opening and quitting work in no app, and take no permission.
    var isForNoApp: Bool {
        switch self {
        case .open, .quitApp: true
        default: false
        }
    }

    /// Can bring another app forward. Text alone cannot.
    var bringsForward: Bool {
        switch self {
        case .click, .pressElement, .drag, .key, .holdKey, .open, .quitApp: true
        default: pressesReturn
        }
    }

    /// The key it presses or holds.
    var combo: KeyCombo? {
        switch self {
        case .key(let combo, _), .holdKey(let combo, _): combo
        default: nil
        }
    }

    /// What it types.
    var text: String? {
        switch self {
        case .type(let text), .typeInto(_, let text, _): text
        default: nil
        }
    }

    /// How many presses it is.
    var times: Int {
        switch self {
        case .click(_, _, let count, _), .key(_, let count): count
        default: 1
        }
    }

    /// The keys held while the pointer does it.
    var held: KeyModifiers {
        switch self {
        case .click(_, _, _, let held), .drag(_, _, let held): held
        default: []
        }
    }

    /// Reaches the app in front through the keyboard.
    var usesKeyboard: Bool { combo != nil || text != nil }

    /// A line break in typed text is a Return press.
    /// Something may have to come from a server, and the screen moves before that does.
    var turnsPage: Bool { if case .open = self { true } else { pressesReturn } }
    var pressesReturn: Bool { combo?.plain == "return" || text?.contains("\n") == true }

    /// Text as he may type it: line breaks are "\n", and no control character but Tab survives. In a terminal the others
    /// are keys (0x0F runs the line), as 0xF700 and up are to every app (arrows, F keys), so they go before the text is judged.
    public static func typable(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return String(String.UnicodeScalarView(unified.unicodeScalars.filter { u in
            !((0x00...0x08).contains(u.value) || (0x0B...0x1F).contains(u.value) || (0x7F...0x9F).contains(u.value) || (0xF700...0xF747).contains(u.value))
        }))
    }
}

/// Something on the screen that he shows the user.
public enum HandsSpot: Sendable, Equatable {
    case element(Int)
    /// In pt.
    case area(CGRect)
}

/// One validated tool call of a reply.
public struct HandsCall: Sendable, Equatable {
    public var tool: String
    public var action: HandsAction
    /// The model's one-line status for this action; may be empty.
    public var say: String
    /// The call as the model reads it back in its history: `click {"x":10,"y":20,…}`.
    public var label: String
}

/// A tool call that is not carried out, and why. The reason goes back to the model, not to the user.
public struct HandsRejection: Error, Sendable, Equatable {
    public var label: String
    public var reason: String
    /// A tool of ours, whatever was wrong with its arguments.
    public var tool: String?
}

extension HandsAction {
    /// Nothing the model returns is trusted: the tool must be one of ours, every argument present and
    /// of its type, points on the screen, element numbers in the list, text of a sane size.
    /// - Parameters:
    ///   - screen: the screenshot's size in px.
    ///   - scale: pt per px.
    ///   - elements: how many elements this step's list has.
    ///   - tools: what the model was offered.
    public static func parse(name: String, arguments: JSONValue, screen: CGSize, scale: Double, elements: Int, tools: [LLMTool] = HandsTools.all) throws -> HandsCall {
        let tool = tools.first { $0.name == name }
        let label = Self.label(tool?.name, arguments)
        guard let tool else {
            let shown = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" }.prefix(30).map(Character.init))
            throw HandsRejection(label: label, reason: "I don't know how to \(shown.isEmpty ? "do that" : shown).", tool: nil)
        }
        let args = Arguments(value: arguments, screen: screen, scale: scale)
        do {
            guard arguments.members != nil else { throw HandsError("the arguments must be a JSON object") }
            let say = (arguments["say"]?.string ?? "").oneLine.clipped(HandsLimits.statusCharacters)
            return HandsCall(tool: name, action: try action(name, args, elements: elements, plays: tool.schema["properties"]?["go_on"] != nil), say: say, label: label)
        } catch let error as HandsError {
            throw HandsRejection(label: label, reason: error.message, tool: name)
        }
    }

    /// - Parameter plays: only who makes a chess move is asked how many.
    private static func action(_ name: String, _ a: Arguments, elements: Int, plays: Bool) throws -> HandsAction {
        switch name {
        case "plan": return .plan(try a.text("steps", limit: 2000))
        case "ask_user": return .ask(try a.text("question", limit: HandsLimits.questionScalars).oneLine)
        case "done": return .done(try a.text("result", limit: 2000))
        case "press_element": return .pressElement(try a.element("element", count: elements))
        case "type_into":
            // Without a word on it nothing that stands there is lost.
            return .typeInto(element: try a.element("element", count: elements), text: try a.typed("text"), place: (try? a.choice("place", TextPlace.self)) ?? .end)
        case "open": return .open(try a.text("target", limit: 2048).oneLine)
        case "quit_app": return .quitApp(try a.text("app", limit: 100).oneLine)
        case "click":
            let button = try a.choice("button", MouseButton.self)
            return .click(at: try a.point("x", "y"), button: button, count: min(3, max(1, try a.integer("count"))), modifiers: try a.modifiers("modifiers"))
        case "move": return .move(to: try a.point("x", "y"))
        case "drag":
            return .drag(from: try a.point("from_x", "from_y"), to: try a.point("to_x", "to_y"), modifiers: try a.modifiers("modifiers"))
        case "scroll":
            let amount = min(HandsLimits.scrollNotches, max(1, try a.integer("amount")))
            return .scroll(at: try a.point("x", "y"), direction: try a.choice("direction", ScrollDirection.self), amount: amount,
                           modifiers: try a.modifiers("modifiers"))
        case "type": return .type(try a.typed("text"))
        case "key":
            // Lenient on purpose: a repeat that is zero, negative, fractional, huge or not a number is brought into 1...100.
            // Clamped before it becomes an Int: a larger number than an Int holds would end the app.
            let repeats = Int(min(Double(HandsLimits.keyRepeats), max(1, a.value["repeat"]?.double ?? 1)))
            return .key(try a.combo("keys"), repeats: repeats)
        case "hold_key":
            let seconds = try a.number("seconds")
            return .holdKey(try a.combo("keys"), seconds: min(seconds > 0 ? seconds : 1, HandsLimits.holdSeconds))
        case "screenshot": return .screenshot
        case "zoom": return .zoom(try a.region())
        case "show_element": return .show(.element(try a.element("element", count: elements)), text: try a.toDo(), last: try a.flag("last"))
        case "show_area": return .show(.area(try a.region()), text: try a.toDo(), last: try a.flag("last"))
        case "chess_move":
            var board = try ChessBoard(fen: try a.text("fen", limit: 100), area: try a.region(), whiteBelow: try a.flag("white_at_bottom"),
                                         opponent: try a.choice("opponent", ChessBoard.Opponent.self))
            if plays { board.goesOn = try a.flag("go_on") }
            return .chess(board)
        case "wait":
            let seconds = try a.number("seconds")
            return .wait(min(seconds > 0 ? seconds : 1, HandsLimits.waitSeconds))
        default: throw HandsError("I don't know how to \(name).")
        }
    }

    /// `say` is left out: it is for the user, and the model has no use for reading it again.
    private static func label(_ tool: String?, _ arguments: JSONValue) -> String {
        var shown = arguments
        shown["say"] = nil
        return "\(tool ?? "an unknown tool") \(shown.serialized().clipped(300))"
    }
}

private struct Arguments {
    let value: JSONValue
    let screen: CGSize
    let scale: Double

    private func raw(_ key: String) throws -> JSONValue {
        guard let raw = value[key] else { throw HandsError("\(key) is missing") }
        return raw
    }

    private func string(_ key: String) throws -> String {
        guard let text = try raw(key).string else { throw HandsError("\(key) must be a string") }
        return text
    }

    /// - Parameter limit: in code points, as the island counts what it can show.
    func text(_ key: String, limit: Int) throws -> String {
        let trimmed = try string(key).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw HandsError("\(key) is empty") }
        let count = trimmed.unicodeScalars.count
        guard count <= limit else { throw HandsError("\(key) is too long (\(count) characters; at most \(limit))") }
        return trimmed
    }

    /// Text for the keyboard: made typable first, so what is checked is exactly what gets typed.
    func typed(_ key: String) throws -> String {
        let clean = HandsAction.typable(try string(key))
        guard !clean.isEmpty else { throw HandsError("\(key) is empty") }
        // It moves on to a button, which the next space presses, or to a password field. As a key of its own it is followed by a fresh look.
        guard !clean.contains("\t") else { throw HandsError("\(key) has a Tab in it: fill one field at a time, and press Tab with key") }
        guard clean.count <= HandsLimits.typedCharacters else {
            throw HandsError("\(key) is too long (\(clean.count) characters; at most \(HandsLimits.typedCharacters) per action)")
        }
        return clean
    }

    func number(_ key: String) throws -> Double {
        guard let number = try raw(key).double, number.isFinite else { throw HandsError("\(key) must be a number") }
        return number
    }

    func integer(_ key: String) throws -> Int {
        let number = try self.number(key)
        guard abs(number) < 1e9 else { throw HandsError("\(key) is out of range") }
        return Int(number.rounded())
    }

    func element(_ key: String, count: Int) throws -> Int {
        let id = try integer(key)
        guard id >= 1, id <= count else { throw HandsError("no element #\(id) on screen now") }
        return id
    }

    func point(_ x: String, _ y: String) throws -> CGPoint {
        let px = try integer(x), py = try integer(y)
        guard px >= 0, py >= 0, Double(px) < Double(screen.width), Double(py) < Double(screen.height) else {
            throw HandsError("\(px),\(py) is off the screen, which is \(Int(screen.width))x\(Int(screen.height)) pixels")
        }
        return CGPoint(x: Double(px) * scale, y: Double(py) * scale)
    }

    func region() throws -> CGRect {
        let from = try point("left", "top"), to = try point("right", "bottom")
        guard to.x - from.x >= 8, to.y - from.y >= 8 else { throw HandsError("the region is too small: right and bottom must be at least 8 pixels past left and top") }
        return CGRect(x: from.x, y: from.y, width: to.x - from.x, height: to.y - from.y)
    }

    /// What the user reads beside the ring.
    func toDo() throws -> String {
        let text = try string("text").oneLine.clipped(HandsLimits.statusCharacters)
        guard !text.isEmpty else { throw HandsError("text is empty") }
        return text
    }

    func flag(_ key: String) throws -> Bool {
        guard let flag = try raw(key).bool else { throw HandsError("\(key) must be true or false") }
        return flag
    }

    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T where T.RawValue == String {
        guard let choice = try raw(key).string.flatMap({ T(rawValue: $0.lowercased()) }) else {
            throw HandsError("\(key) must be one of: \(T.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        return choice
    }

    /// Keys held during a click, a drag or a scroll: "" for none, or "shift", "cmd+shift".
    func modifiers(_ key: String) throws -> KeyModifiers {
        try KeyCombo.parse(string(key)).modifiers
    }

    func combo(_ key: String) throws -> KeyCombo {
        let written = try text(key, limit: 60)
        let combo = try KeyCombo.parse(written)
        guard combo.key != nil else { throw HandsError("no key in \(written)") }
        return combo
    }
}
