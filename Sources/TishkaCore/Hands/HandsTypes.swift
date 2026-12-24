import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// What Tishka's hands see and touch, as plain values. The Mac shell fills them in; every rule
// about them lives in this directory and is tested without a screen.
//
// Units: **px** are screenshot pixels, the model's coordinate space. **pt** are global screen
// points with the origin at the top left of the main display (what CGEvent and Accessibility use).

/// Something the hands could not do, as one sentence that may be shown to the user.
public struct HandsError: Error, Sendable, Equatable {
    public var message: String
    /// The rules' own no: the user reads the sentence as it is.
    public var refused: Bool
    public init(_ message: String, refused: Bool = false) { self.message = message; self.refused = refused }
}

/// The numbers a task lives by.
public enum HandsLimits {
    /// Wall clock for a whole task, questions and permission setup included.
    public static let taskSeconds: TimeInterval = 300
    /// A step is one model request and the actions it returns.
    public static let steps = 30
    /// How long a question waits. No answer is a no.
    public static let answerSeconds: TimeInterval = 120
    public static let permissionPoll: TimeInterval = 1.5
    /// Screenshots are this many pixels on their long edge; the model's coordinates live in that space.
    public static let screenshotLongEdge = 1024
    public static let replyTokens = 2048
    /// Roomy on purpose: the fast model may think first, and a cut-off verdict only means one more question.
    public static let quickCheckTokens = 600
    public static let historyLines = 15
    public static let riskLines = 5
    public static let noteCharacters = 160
    /// With fewer elements than this the list is not enough to work from: the step gets a screenshot.
    public static let fewElements = 5
    public static let typedCharacters = 4000
    /// What the island shows of a question. A longer one is never asked: the cut is where the rest would hide.
    public static let questionCharacters = Island.Text.question
    public static let waitSeconds = 30.0
    public static let holdSeconds = 300.0
    public static let keyRepeats = 100
    public static let scrollNotches = 50
    /// What the island shows of a sentence the model wrote.
    public static let statusCharacters = 200
}

/// Pauses that let the screen catch up. Tests run without them.
public struct HandsPauses: Sendable, Equatable {
    public var settle: TimeInterval = 0.25
    // ponytail: a fixed wait after `open`; wait for the app's activation notification if 0.8 s proves too short or too long.
    public var afterOpen: TimeInterval = 0.8
    /// Before looking again whether a stopped process let go of its port.
    public var afterStop: TimeInterval = 0.4
    public init() {}
    public static let none: HandsPauses = { var p = HandsPauses(); p.settle = 0; p.afterOpen = 0; p.afterStop = 0; return p }()
}

public struct HandsApp: Sendable, Equatable {
    public var name: String
    public var bundleID: String?
    public var pid: Int32
    public init(name: String, bundleID: String? = nil, pid: Int32 = 0) { self.name = name; self.bundleID = bundleID; self.pid = pid }

    func isSame(as other: HandsApp) -> Bool {
        if let a = bundleID, let b = other.bundleID, !a.isEmpty, !b.isEmpty { return a == b }
        return name == other.name
    }
}

/// One line of the accessibility list: a control or a label of the task app.
public struct HandsElement: Sendable, Equatable {
    /// 1-based, as the model writes it ("#3"). Valid until the next read.
    public var id: Int
    /// Index into the windows of the same read.
    public var window: Int
    public var role: String
    public var subrole: String?
    /// The control's own title, description or placeholder. Never what a field holds.
    public var name: String?
    public var value: String?
    /// In pt.
    public var frame: CGRect
    public init(id: Int, window: Int = 0, role: String, subrole: String? = nil, name: String? = nil, value: String? = nil, frame: CGRect) {
        self.id = id; self.window = window; self.role = role; self.subrole = subrole; self.name = name; self.value = value; self.frame = frame
    }
    public var center: CGPoint { CGPoint(x: frame.midX, y: frame.midY) }
}

public struct HandsWindow: Sendable, Equatable {
    public var app: String
    public var title: String
    public var front: Bool
    public init(app: String, title: String = "", front: Bool) { self.app = app; self.title = title; self.front = front }
}

/// The task app's windows and what is in them, front window first.
public struct HandsScreen: Sendable, Equatable {
    public var elements: [HandsElement]
    public var windows: [HandsWindow]
    public init(elements: [HandsElement] = [], windows: [HandsWindow] = []) { self.elements = elements; self.windows = windows }
}

/// What an action lands on: an element of the list, whatever is under a click, or whatever has the keyboard.
public struct HandsTarget: Sendable, Equatable {
    public var role: String?
    public var subrole: String?
    /// The control's own title. Never a field's contents: it goes into questions and into the quick check.
    public var name: String?
    public var app: String?
    public var appID: String?
    public init(role: String? = nil, subrole: String? = nil, name: String? = nil, app: String? = nil, appID: String? = nil) {
        self.role = role; self.subrole = subrole; self.name = name; self.app = app; self.appID = appID
    }
}

public enum MouseButton: String, Sendable, Equatable, CaseIterable { case left, right, middle }
public enum ScrollDirection: String, Sendable, Equatable, CaseIterable { case up, down, left, right }

/// What the native layer is asked to do. Points are pt; the gate has already said yes.
public enum HandsInput: Sendable, Equatable {
    case click(at: CGPoint, button: MouseButton, count: Int, modifiers: KeyModifiers)
    case move(to: CGPoint)
    case drag(from: CGPoint, to: CGPoint, modifiers: KeyModifiers)
    /// `amount` notches of three lines each.
    case scroll(at: CGPoint, direction: ScrollDirection, amount: Int, modifiers: KeyModifiers)
    /// A line break is a Return press.
    case type(String)
    case key(KeyCombo, repeats: Int)
    case hold(KeyCombo, seconds: Double)
    /// The accessibility "press" on element #n; the real pointer stays where it is.
    case press(element: Int)
    /// Give element #n the keyboard.
    case focus(element: Int)
}

/// Where `open` really goes: worked out once, judged, and then opened, so the three cannot disagree.
public enum OpenPlace: Sendable, Equatable {
    /// An http(s) or mailto link.
    case url(String)
    /// A file, a folder or an app bundle, with every symlink and `..` resolved.
    case path(String)
}

public struct HandsClipboard: Sendable, Equatable {
    /// Its text; empty when it holds something else or nothing.
    public var text: String
    /// Changes whenever the clipboard does, text or not.
    public var change: Int
    public init(text: String, change: Int) { self.text = text; self.change = change }
}
