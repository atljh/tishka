import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A screenshot as the model gets it. It lives in memory only.
public struct HandsShot: Sendable, Equatable {
    public var jpeg: Data
    /// Of the screen in it, in px. The rest of the square is black.
    public var size: CGSize
    public init(jpeg: Data, size: CGSize) { self.jpeg = jpeg; self.size = size }
}

/// The Mac as the hands use it. The real one is in TishkaKit; tests run whole tasks on a fake.
/// Nothing here decides anything: every rule about what may happen is in the engine and the gate.
@MainActor public protocol HandsDesktop: AnyObject {
    /// What this process may do right now. Never prompts.
    func permissions() -> SetupState
    /// The system's own prompts for whatever `state` says is missing, and the Settings pane of the first of them.
    func requestPermissions(_ state: SetupState)
    /// The main display, in pt.
    var screenSize: CGSize { get }
    /// The app in front, Tishka aside.
    func frontApp() -> HandsApp?
    /// What the user has been doing since `begin`.
    var user: HandsUser { get }
    /// Bring it forward so keys reach it. false: it did not come forward, or is not running any more.
    func activate(_ app: HandsApp) async -> Bool
    /// Its windows and what is in them. Element ids are valid until the next call.
    func elements(of app: HandsApp, _ look: HandsLook) async -> HandsScreen
    /// The page in its front window, if it is a browser. The numbers of the last list stay good.
    func page(of app: HandsApp) async -> HandsPage?
    /// Where element #n of the last list is now, in pt; nil when it is gone.
    func frame(of element: Int) async -> CGRect?
    /// Where a click (pt) does what a press of element #n would, if it knows no press. nil: it knows one. Throws `HandsError`
    /// when something else lies there.
    func clickSpot(of element: Int) async throws -> CGPoint?
    /// What is at a point (pt), or with nil what has the keyboard. The app is filled in whenever it is known.
    func inspect(at point: CGPoint?) async -> HandsTarget?
    /// The menu that is open. It takes every key, whatever the app says has the keyboard.
    func openMenu() async -> HandsTarget?
    /// Element #n of the last list as it is now; nil when it is gone.
    func inspect(element id: Int) async -> HandsTarget?
    /// Whether that very element has the keyboard now.
    func hasKeyboard(element id: Int) async -> Bool
    /// Whether all of the text with the keyboard is selected now. nil: nobody can tell.
    func isAllSelected() async -> Bool?
    /// The button that Return presses in the window with the keyboard; nil when it names none.
    func defaultButton() async -> HandsTarget?
    /// Takes the keyboard from whichever window of Tishka's own has it, so that keys reach the app in front.
    /// false: a window kept it.
    func freeKeyboard() async -> Bool
    /// Shows where he is about to act, in pt. Nothing waits for it to get there. The pointer itself stays where it is.
    func point(at point: CGPoint)
    /// Moves the pointer itself there, in pt, for whatever shows only under it. false: it was there already.
    func hover(at point: CGPoint) -> Bool
    /// Whether the pointer is there already, in pt.
    func isPointer(at point: CGPoint) -> Bool
    /// Whether what lies there, in pt, is part of a web page, or may be.
    func isInPage(at point: CGPoint) async -> Bool
    /// Puts the ring up with a line beside it, and returns once it is there.
    /// - Parameter stays: he is done with it, and the user may not be: after `end` it is still there, until its own fate, another
    ///   app or five minutes take it away.
    func circle(_ ring: HandsRing, _ text: String, stays: Bool) async
    /// The ring goes. `pressed`: because the user did what it said.
    func uncircle(pressed: Bool)
    /// The main display or a part of it (pt), without Tishka's own windows, in a square of `side` pixels. Throws `HandsError`.
    func screenshot(region: CGRect?, side: Int) async throws -> HandsShot
    /// `area` (pt) without Tishka's own windows, stretched to `side` x `side` pixels: red, green and blue, row by row from the top.
    /// nil: there is no picture.
    func pixels(of area: CGRect, side: Int) async -> [UInt8]?
    /// Gives element #n the keyboard, or throws `HandsError`.
    func focus(element id: Int, at place: TextPlace) async throws
    /// What goes through the pointer, the keyboard or an element; the gate has already said yes to it.
    /// Throws `HandsError` with a reason the model can read. Ends early, with everything let go, when the task is cancelled,
    /// and for keys as soon as anything but `app` would get them: another app, or a window of Tishka's own.
    func perform(_ action: HandsAction, in app: HandsApp?) async throws
    /// Returns the app that came forward, when the system says which.
    func open(_ place: OpenPlace) async throws -> HandsApp?
    /// Which app opens what is at `path`; nil when nothing does, or nothing is there.
    func opener(of path: String) async -> HandsOpener?
    /// The bundle path of the installed app someone called `name`.
    func locateApp(_ name: String) async -> String?
    /// Whether it shows web pages, in tabs.
    func isBrowser(_ app: HandsApp) async -> Bool
    /// The apps with a Dock presence.
    func runningApps() -> [HandsApp]
    /// Ask it to quit, the way its own Quit command would. false: it did not take the request.
    func quit(_ app: HandsApp) -> Bool
    /// - Parameter reading: its text too, which can make the system tell the user that his clipboard was read.
    func clipboard(reading: Bool) async -> HandsClipboard
    /// A task that uses the keyboard and the pointer begins: show where he acts, listen for Esc twice, see what the user does.
    /// - Parameter onAct: told at once whenever `user.acts` goes up.
    func begin(onStop: @escaping @MainActor () -> Void, onAct: @escaping @MainActor () -> Void)
    /// It is over, however it ended: the drop goes away, unless a ring stays, and nobody listens for Esc any more. Keys
    /// and buttons need no letting go here: `perform` never returns with one held.
    func end()
    /// A line beside the drop while he works.
    func say(_ text: String)
}

/// What the quick Mac commands need from the system.
@MainActor public protocol MacSystem: AnyObject {
    /// The system's own lock shortcut. Needs Accessibility.
    func lockScreen() async throws
    /// The text on the main display, line by line, read on this Mac.
    func screenText() async throws -> [String]
    /// What the QR codes and barcodes on the main display say.
    func screenCodes() async throws -> [String]
    func copy(_ text: String)
    func sleepDisplay() async throws
    func emptyTrash() async throws
    /// How many disks were ejected.
    func ejectAll() async throws -> Int
    /// nil: switch to the other one.
    func setDarkMode(_ on: Bool?) async throws
    func setDesktopIcons(shown: Bool) async throws
    /// Takes all windows out of the way, and the next time brings them back.
    func showDesktop() async throws
    /// false: the app in front has no window, or none that moves.
    func placeWindow(_ place: WindowPlace) async -> Bool
    /// Tells the window it would move from every other. 0: there is none.
    func frontWindow() async -> Int
    /// - Returns: how loud it is now, in hundredths; nil where what plays the sound has no volume to set, as many a television.
    func setSound(_ sound: MacCommand.Sound) async throws -> Int?
    func listeners(on port: Int) async throws -> [PortListener]
    /// Ask a process to stop (SIGTERM).
    func terminate(_ pid: Int32)
    var userName: String { get }
    var ownPID: Int32 { get }
}

/// Time as a task sees it, so limits and timeouts are tested without waiting for them.
public protocol HandsClock: Sendable {
    var now: Date { get }
    /// Returns at `deadline` (at once when it has passed). Throws `CancellationError` when the task is cancelled first.
    func sleep(until deadline: Date) async throws
}

public struct SystemHandsClock: HandsClock {
    public init() {}
    public var now: Date { Date() }
    public func sleep(until deadline: Date) async throws {
        let seconds = deadline.timeIntervalSinceNow
        if seconds > 0 { try await Task.sleep(for: .seconds(seconds)) }
    }
}
