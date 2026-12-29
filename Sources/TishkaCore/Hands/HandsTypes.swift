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
    /// Some of it was done before it went wrong.
    public var partly: Bool
    public init(_ message: String, refused: Bool = false, partly: Bool = false) { self.message = message; self.refused = refused; self.partly = partly }
}

/// The numbers a task lives by.
public enum HandsLimits {
    /// Wall clock for a whole task, questions included.
    public static let taskSeconds: TimeInterval = 300
    /// How long he waits for his permissions before a task: since macOS 27.3 they take a search in a list, five OKs and a password.
    public static let setupSeconds: TimeInterval = 240
    /// A step is one model request and the actions it returns.
    public static let steps = 30
    /// How long a question waits. No answer is a no.
    public static let answerSeconds: TimeInterval = 120
    public static let permissionPoll: TimeInterval = 1.5
    /// He keeps still until the user's own hands have been for this long.
    public static let userPause: TimeInterval = 1
    public static let frontPoll: TimeInterval = 0.5
    /// An answer to what he asked before the end of a sentence is about the screen as it was then: nobody waits for it longer.
    public static let earlySeconds: TimeInterval = 5
    /// How often he looks whether what he has just done shows.
    public static let glance: TimeInterval = 0.015
    /// How long what is next to press may take to come up, how often he looks for it, and how long only the windows are
    /// asked: a panel is on its way, and "Save" in the menus is another one.
    public static let coming: TimeInterval = 2, comingPoll: TimeInterval = 0.1, windowsFirst: TimeInterval = 0.5
    /// The same for what he has just opened: an app has to start, and a page has to come from its server.
    public static let opening: TimeInterval = 5
    /// How many times more he looks, that often, at a page that is only just being described to him, before the model hears of it.
    public static let wakeLooks = 5
    /// How many times more he looks at an app that has just come up, before the model hears that it has nothing to say.
    public static let startLooks = 6
    /// The same for the app he works in: what he has just told it may keep it busy for a moment.
    public static let busyLooks = 2
    /// How long the last thing he did may take to show, before a model has to look whether the task is done.
    public static let showing: TimeInterval = 1
    /// A model that waits no longer than this waits for the screen, and that has settled once it has changed and kept still this long.
    public static let settling: TimeInterval = 5, still: TimeInterval = 0.8
    /// How often he looks whether the user has pressed what he shows.
    public static let showPoll: TimeInterval = 0.25
    /// Whoever has written something where he showed them to, and nothing more for this long, may be waiting for him.
    public static let writtenPause: TimeInterval = 4
    /// Whoever has passed by this many of his rings in a row is doing something else.
    public static let passedBy = 8
    /// Screenshots are squares of this many pixels a side, with the screen at the top left; the model's coordinates live in
    /// that space. Many models name a place in thousandths of the picture's sides, whatever they are told: here that is a pixel.
    public static let screenshotSide = 1000
    /// Both roomy on purpose: what a model thinks before it answers counts as well, Claude's cannot be told not to, and only
    /// what is used costs anything. A step cut off runs nothing, and a verdict cut off is one more question.
    public static let replyTokens = 8192
    public static let quickCheckTokens = 2000
    public static let historyLines = 15
    public static let riskLines = 5
    public static let noteCharacters = 160
    /// Of what the user says while he works.
    public static let addedCharacters = 1000
    /// How long he waits for the answer to a move at chess before a model looks at the board, how often he looks himself, and
    /// how many moves he makes at the most. A computer may think for longer, once his own move is there to be seen.
    static let answerToMove: TimeInterval = 5, answerOfComputer: TimeInterval = 20, moveShows: TimeInterval = 0.5, answerToPuzzle: TimeInterval = 2.5, boardComes: TimeInterval = 1.5, nextPuzzleComes: TimeInterval = 3, boardPoll: TimeInterval = 0.1, chessMoves = 100
    /// With fewer elements than this the list is not enough to work from: the step gets a screenshot.
    public static let fewElements = 5
    public static let typedCharacters = 4000
    /// What the island shows of a question, in code points. A longer one is never asked: the cut is where the rest would hide.
    public static let questionScalars = Island.Text.confirm
    public static let waitSeconds = 30.0
    public static let holdSeconds = 300.0
    public static let keyRepeats = 100
    public static let scrollNotches = 50
    /// What the island shows of a sentence the model wrote.
    public static let statusCharacters = 200
}

/// Pauses that let the screen catch up.
public struct HandsPauses: Sendable, Equatable {
    /// At the most, where it can be seen that he may go on.
    public var settle: TimeInterval = 0.25
    /// Between moving the pointer somewhere and looking what is there now.
    public var hover: TimeInterval = 0.1
    /// Until the pointer, or a click, has got to the app it is meant for. Of a press the app itself says that it is over.
    public var click: TimeInterval = 0.04
    /// After `open`: at the most for an app or a file, and always for a page, which comes when its server answers.
    public var afterOpen: TimeInterval = 0.8
    /// Before looking again whether a stopped process let go of its port.
    public var afterStop: TimeInterval = 0.4
    public init() {}
}

public struct HandsApp: Sendable, Equatable {
    public var name: String
    public var bundleID: String?
    public var pid: Int32
    public init(name: String, bundleID: String? = nil, pid: Int32 = 0) {
        // The pages of every app are drawn by processes that share one id. "Safari Web Content" is Safari, and not Mail.
        let page = bundleID == "com.apple.WebKit.WebContent"
        self.name = page ? name.replacingOccurrences(of: " Web Content", with: "") : name
        self.bundleID = page ? nil : bundleID
        self.pid = pid
    }

    func isSame(as other: HandsApp) -> Bool {
        if let a = bundleID, let b = other.bundleID, !a.isEmpty, !b.isEmpty { return a == b }
        return name == other.name
    }
}

/// The user at the mouse and the keyboard while a task runs, his own input aside.
public struct HandsUser: Sendable, Equatable {
    /// When they last did anything there.
    public var last: Date?
    /// How many times they clicked, typed or scrolled outside Tishka's own windows: each can have changed what is on the screen.
    public var acts = 0
    /// How many of them were clicks, and where the last one was, in pt.
    public var clicks = 0
    public var clicked: CGPoint?
    /// How often the left button was let go, and where last: what is dragged ends there. No act of its own.
    public var releases = 0
    public var released: CGPoint?
    /// Whether that was one with the right button, or with Control held.
    public var right = false
    /// How many of them only scrolled.
    public var scrolls = 0
    /// How many of them wrote something, or took a letter back.
    public var letters = 0
    /// How many of them were only ⌘, ⌃ or ⌥ going down, or ⌘↩, the keys that say yes to him.
    public var signs = 0
    /// They are writing to him: a window of his own has the keyboard for that.
    public var writing = false
    public init() {}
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
    /// Something can be written in it.
    var isField: Bool { HandsTarget(role: role).isText }
    /// Should it know no press, a click in its middle does what one would.
    var takesClicks: Bool { role != "AXSlider" && role != "AXIncrementor" }
    /// What to call it: a label is its own text, and a field without a name is told by what stands in it.
    var label: String? { name ?? (role == "AXStaticText" || isField ? value : nil) }
    /// What somebody who sees it can call it. A pop-up button without a name shows what is chosen.
    var caption: String? { name ?? (role == "AXStaticText" || role == "AXPopUpButton" ? value : nil) }
}

/// The page in the front window of a browser, as the browser tells it.
public struct HandsPage: Sendable, Equatable {
    public struct Part: Sendable, Equatable {
        /// What the page itself calls it, for its own use.
        public var classes: [String], text: String?
        /// In pt.
        public var frame: CGRect
        public init(classes: [String] = [], text: String? = nil, frame: CGRect) { self.classes = classes; self.text = text; self.frame = frame }
    }
    /// The host and the path, and nothing behind them.
    public var address: String
    /// What of the page can be on the display, in pt: a part lies where it lies, scrolled out of sight or not.
    public var sight: CGRect
    public var parts: [Part]
    public init(address: String, sight: CGRect, parts: [Part]) { self.address = address; self.sight = sight; self.parts = parts }
}

/// Which elements of an app he wants to know.
public enum HandsLook: Sendable, Equatable {
    /// What is in its windows, for a model to work from.
    case windows
    /// The same once more, only to compare: the numbers of the last list stay good.
    case again
    /// He will put a ring round one of them: its menu bar as well, with what the menu that is open says, and only what is
    /// really to be seen.
    case toShow
    /// Only what is called that: in the window in front, or else in the others and in the menus. The items of a closed menu
    /// have no place on the screen, and can be pressed all the same.
    case called(SpokenName)
    /// Only that button of the window in front, by its subrole: every window has it, and none says its name.
    case button(String)
    /// What its windows have around their pages: a browser's tabs are there, and nothing has to be read or woken for them.
    case tabs
}

public struct HandsWindow: Sendable, Equatable {
    public var app: String
    public var title: String
    public var front: Bool
    /// The app's menu bar, with the menu that is open.
    public var menuBar: Bool
    public init(app: String, title: String = "", front: Bool, menuBar: Bool = false) {
        self.app = app; self.title = title; self.front = front; self.menuBar = menuBar
    }
}

/// The task app's windows and what is in them, front window first.
public struct HandsScreen: Sendable, Equatable {
    public var elements: [HandsElement]
    public var windows: [HandsWindow]
    /// How many more of its windows stand on another display, where he sees nothing.
    public var unseen = 0
    /// Why nothing is listed, where the app says so: it does not answer at all, or it has no window open.
    public var silent = false, windowless = false
    /// It says what is on its pages only when somebody asks, and that has just begun: most of it is still to come.
    public var woken = false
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
    /// What stands in a text field, for the user's own question: no log, no history and no model gets it, but for the
    /// site of an address that may be opened. nil: it holds a secret, or nobody can tell what stands there.
    public var value: String?
    /// What kind of address a link leads to: "https", "shortcuts".
    public var scheme: String?
    /// Which one it is: two buttons of one name are two. nil: nobody can tell.
    public var element: Int?
    public init(role: String? = nil, subrole: String? = nil, name: String? = nil, app: String? = nil, appID: String? = nil, value: String? = nil,
                scheme: String? = nil, element: Int? = nil) {
        self.role = role; self.subrole = subrole; self.name = name; self.app = app; self.appID = appID; self.value = value
        self.scheme = scheme; self.element = element
    }
    public var isText: Bool { RiskRules.isText(self) }
}

public enum MouseButton: String, Sendable, Equatable, CaseIterable { case left, right, middle }
public enum ScrollDirection: String, Sendable, Equatable, CaseIterable { case up, down, left, right }
/// Where in a field a text goes: after what stands there, before it, or in its place.
public enum TextPlace: String, Sendable, Equatable, CaseIterable { case end, start, replace }

/// Where `open` really goes: worked out once, judged, and then opened, so the three cannot disagree.
public enum OpenPlace: Sendable, Equatable {
    /// An http(s) or mailto link.
    case url(String)
    /// A file, a folder or an app bundle, with every symlink and `..` resolved.
    case path(String)
}

public struct HandsClipboard: Sendable, Equatable {
    /// Changes whenever the clipboard does.
    public var change: Int
    /// It holds text, and neither files nor a picture.
    public var isText: Bool
    /// The text itself, where it was asked for.
    public var text: String?
    public init(change: Int = 0, isText: Bool = false, text: String? = nil) { self.change = change; self.isText = isText; self.text = text }
}

/// The app that would open a file.
public struct HandsOpener: Sendable, Equatable {
    public var name: String
    /// Every file of that kind opens with it. A file can carry an opener of its own.
    public var usual: Bool
    /// It is a plain folder, which only shows what is in it.
    public var folder: Bool
    public init(name: String, usual: Bool, folder: Bool = false) { self.name = name; self.usual = usual; self.folder = folder }
}
