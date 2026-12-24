import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Everything the model can ask the hands to do, after validation. Points and rectangles are px.
public enum HandsAction: Sendable, Equatable {
    /// Write or replace the plan. Nothing happens on the Mac.
    case plan(String)
    /// The model's own "may I?", right before something consequential.
    case ask(String)
    case pressElement(Int)
    case typeInto(element: Int, text: String)
    case open(String)
    case quitApp(String)
    /// `at` nil: where the pointer is (only an instant command says that; the model always names a point).
    case click(at: CGPoint?, button: MouseButton, count: Int, modifiers: KeyModifiers)
    case move(to: CGPoint)
    case drag(from: CGPoint, to: CGPoint, modifiers: KeyModifiers)
    case scroll(at: CGPoint?, direction: ScrollDirection, amount: Int, modifiers: KeyModifiers)
    case type(String)
    case key(KeyCombo, repeats: Int)
    case holdKey(KeyCombo, seconds: Double)
    case screenshot
    case zoom(CGRect)
    case wait(Double)

    /// The tool the model called for it.
    public var tool: String {
        switch self {
        case .plan: "plan"
        case .ask: "ask_user"
        case .pressElement: "press_element"
        case .typeInto: "type_into"
        case .open: "open"
        case .quitApp: "quit_app"
        case .click: "click"
        case .move: "move"
        case .drag: "drag"
        case .scroll: "scroll"
        case .type: "type"
        case .key: "key"
        case .holdKey: "hold_key"
        case .screenshot: "screenshot"
        case .zoom: "zoom"
        case .wait: "wait"
        }
    }

    /// Changes nothing on the Mac, so it is never recorded as something he did.
    public var isLook: Bool {
        switch self {
        case .plan, .ask, .screenshot, .zoom, .wait, .move: true
        default: false
        }
    }

    /// Reaches the app in front through the keyboard.
    var usesKeyboard: Bool {
        switch self {
        case .type, .typeInto, .key, .holdKey: true
        default: false
        }
    }

    /// How often its key is pressed.
    var times: Int { if case .key(_, let repeats) = self { repeats } else { 1 } }

    /// Text as he may type it: line breaks are "\n", and no control character but Tab survives. In a terminal the others
    /// are keys (0x0F runs the line), as 0xF700 and up are to every app (arrows, F keys), so they go before the text is judged.
    public static func typable(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        return String(String.UnicodeScalarView(unified.unicodeScalars.filter { u in
            !((0x00...0x08).contains(u.value) || (0x0B...0x1F).contains(u.value) || (0x7F...0x9F).contains(u.value) || (0xF700...0xF747).contains(u.value))
        }))
    }
}

/// One validated tool call of a reply.
public struct HandsCall: Sendable, Equatable {
    public var action: HandsAction
    /// The model's one-line status for this action; may be empty.
    public var say: String
    /// The call as the model reads it back in its history: `click {"x":10,"y":20,…}`.
    public var label: String
    public init(action: HandsAction, say: String = "", label: String) { self.action = action; self.say = say; self.label = label }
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
    ///   - elements: how many elements this step's list has.
    public static func parse(name: String, arguments: JSONValue, screen: CGSize, elements: Int) throws -> HandsCall {
        let known = HandsTools.names.contains(name)
        let label = Self.label(known ? name : nil, arguments)
        guard known else {
            let shown = String(name.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "_" }.prefix(30).map(Character.init))
            throw HandsRejection(label: label, reason: "I don't know how to \(shown.isEmpty ? "do that" : shown).", tool: nil)
        }
        let args = Arguments(value: arguments, screen: screen)
        do {
            guard arguments.members != nil else { throw Problem("the arguments must be a JSON object") }
            let say = (arguments["say"]?.string ?? "").oneLine.clipped(HandsLimits.statusCharacters)
            return HandsCall(action: try action(name, args, elements: elements), say: say, label: label)
        } catch let problem as Problem {
            throw HandsRejection(label: label, reason: problem.text, tool: name)
        } catch let error as HandsError {
            throw HandsRejection(label: label, reason: error.message, tool: name)
        }
    }

    private static func action(_ name: String, _ a: Arguments, elements: Int) throws -> HandsAction {
        switch name {
        case "plan": return .plan(try a.text("steps", limit: 2000))
        case "ask_user": return .ask(try a.text("question", limit: HandsLimits.questionCharacters).oneLine)
        case "press_element": return .pressElement(try a.element("element", count: elements))
        case "type_into":
            return .typeInto(element: try a.element("element", count: elements), text: try a.typed("text"))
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
        case "zoom":
            let a0 = try a.point("left", "top"), a1 = try a.point("right", "bottom")
            guard a1.x - a0.x >= 8, a1.y - a0.y >= 8 else { throw Problem("the region is too small: right and bottom must be at least 8 pixels past left and top") }
            return .zoom(CGRect(x: a0.x, y: a0.y, width: a1.x - a0.x, height: a1.y - a0.y))
        case "wait":
            let seconds = try a.number("seconds")
            return .wait(min(seconds > 0 ? seconds : 1, HandsLimits.waitSeconds))
        default: throw Problem("I don't know how to \(name).")
        }
    }

    /// `say` is left out: it is for the user, and the model has no use for reading it again.
    private static func label(_ tool: String?, _ arguments: JSONValue) -> String {
        var shown = arguments
        shown["say"] = nil
        return "\(tool ?? "an unknown tool") \(shown.serialized().clipped(300))"
    }
}

private struct Problem: Error {
    let text: String
    init(_ text: String) { self.text = text }
}

private struct Arguments {
    let value: JSONValue
    let screen: CGSize

    func text(_ key: String, limit: Int) throws -> String {
        guard let raw = value[key] else { throw Problem("\(key) is missing") }
        guard let text = raw.string else { throw Problem("\(key) must be a string") }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw Problem("\(key) is empty") }
        guard trimmed.count <= limit else { throw Problem("\(key) is too long (\(trimmed.count) characters; at most \(limit))") }
        return trimmed
    }

    /// Text for the keyboard: made typable first, so what is checked is exactly what gets typed.
    func typed(_ key: String) throws -> String {
        guard let raw = value[key] else { throw Problem("\(key) is missing") }
        guard let text = raw.string else { throw Problem("\(key) must be a string") }
        let clean = HandsAction.typable(text)
        guard !clean.isEmpty else { throw Problem("\(key) is empty") }
        // It moves on to a button, which the next space presses, or to a password field. As a key of its own it is followed by a fresh look.
        guard !clean.contains("\t") else { throw Problem("\(key) has a Tab in it: fill one field at a time, and press Tab with key") }
        guard clean.count <= HandsLimits.typedCharacters else {
            throw Problem("\(key) is too long (\(clean.count) characters; at most \(HandsLimits.typedCharacters) per action)")
        }
        return clean
    }

    func number(_ key: String) throws -> Double {
        guard let raw = value[key] else { throw Problem("\(key) is missing") }
        guard let number = raw.double, number.isFinite else { throw Problem("\(key) must be a number") }
        return number
    }

    func integer(_ key: String) throws -> Int {
        let number = try self.number(key)
        guard abs(number) < 1e9 else { throw Problem("\(key) is out of range") }
        return Int(number.rounded())
    }

    func element(_ key: String, count: Int) throws -> Int {
        let id = try integer(key)
        guard id >= 1, id <= count else { throw Problem("no element #\(id) on screen now") }
        return id
    }

    func point(_ x: String, _ y: String) throws -> CGPoint {
        let px = try integer(x), py = try integer(y)
        guard px >= 0, py >= 0, Double(px) < Double(screen.width), Double(py) < Double(screen.height) else {
            throw Problem("\(px),\(py) is off the screen, which is \(Int(screen.width))x\(Int(screen.height)) pixels")
        }
        return CGPoint(x: px, y: py)
    }

    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T where T.RawValue == String {
        guard let raw = value[key] else { throw Problem("\(key) is missing") }
        guard let text = raw.string, let choice = T(rawValue: text.lowercased()) else {
            throw Problem("\(key) must be one of: \(T.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        return choice
    }

    /// Keys held during a click, a drag or a scroll: "" for none, or "shift", "cmd+shift".
    func modifiers(_ key: String) throws -> KeyModifiers {
        guard let raw = value[key] else { throw Problem("\(key) is missing") }
        guard let text = raw.string else { throw Problem("\(key) must be a string") }
        return try KeyCombo.parse(text).modifiers
    }

    func combo(_ key: String) throws -> KeyCombo {
        let written = try text(key, limit: 60)
        let combo = try KeyCombo.parse(written)
        guard combo.key != nil else { throw Problem("no key in \(written)") }
        return combo
    }
}
