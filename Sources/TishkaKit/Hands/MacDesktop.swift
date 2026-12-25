import AppKit
import ApplicationServices
import TishkaCore
import UniformTypeIdentifiers

/// The Mac as Tishka's hands use it: what is in front, what is on screen, the keyboard and the
/// pointer. Nothing here decides anything: `HandsEngine` and its gate have said yes before any of
/// it is called. The one rule kept here is the one only this side can see: he never acts on his
/// own windows.
@MainActor final class MacDesktop: HandsDesktop {
    private let input: NativeInput
    /// Asks the island to give the keyboard back.
    private let willAct: @MainActor () -> Void
    /// The user is writing to Tishka.
    private let isWriting: @MainActor () -> Bool
    /// Told when he begins to show the user something on the screen, and when nothing of it is left there.
    private let onPointing: @MainActor (Bool) -> Void
    private let reader = AccessibilityReader()
    /// Made for the first task: at rest he keeps no windows of his own.
    private(set) lazy var drop = DropCursor()
    private(set) lazy var ring = Ring()
    /// He is showing the user something, or the last ring is still up.
    private var pointing = false {
        didSet { if pointing || oldValue { onPointing(pointing) } }
    }
    /// The last thing he shows: it outlives its task.
    private var last: HandsRing?
    private var lingering: Task<Void, Never>?
    let monitor = UserMonitor()

    init(input: NativeInput, willAct: @escaping @MainActor () -> Void = {}, isWriting: @escaping @MainActor () -> Bool = { false },
         onPointing: @escaping @MainActor (Bool) -> Void = { _ in }) {
        self.input = input; self.willAct = willAct; self.isWriting = isWriting; self.onPointing = onPointing
    }

    // MARK: - Permissions

    func permissions() -> SetupState { Permissions.setup() }
    func requestPermissions(_ state: SetupState) { Permissions.ask(state) }

    // MARK: - Apps

    private var display: CGRect { CGDisplayBounds(CGMainDisplayID()) }
    var screenSize: CGSize { display.size }
    private var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

    /// The windows on screen that are not Tishka's, front to back. Their places and owners are no
    /// secret: reading them needs no permission.
    private func othersWindows() -> [(pid: pid_t, layer: Int, frame: CGRect)] {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[CFString: Any]] ?? []
        return windows.compactMap { window in
            guard let pid = window[kCGWindowOwnerPID] as? pid_t, pid != getpid(), let layer = window[kCGWindowLayer] as? Int,
                  let bounds = window[kCGWindowBounds] as? NSDictionary, let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
            return (pid, layer, frame)
        }
    }

    /// The app the system calls frontmost, the same one `activate` waits for: it may have no window at
    /// all. Behind a window of Tishka's own it is the app whose window comes next.
    func frontApp() -> HandsApp? {
        let front = NSWorkspace.shared.frontmostApplication
        if let front, front.processIdentifier != getpid() { return HandsApp(front) }
        return othersWindows().lazy.filter { $0.layer == 0 }.compactMap { NSRunningApplication(processIdentifier: $0.pid) }.first.map(HandsApp.init)
    }

    /// The app whose window is on top at `point` (pt), Tishka's own windows aside.
    private func owner(at point: CGPoint) -> HandsApp? {
        othersWindows().first { $0.frame.contains(point) }.flatMap { NSRunningApplication(processIdentifier: $0.pid) }.map(HandsApp.init)
    }

    func activate(_ app: HandsApp) async -> Bool {
        guard let running = NSRunningApplication(processIdentifier: app.pid), !running.isTerminated else { return false }
        if isFront(app.pid) { return true }
        NSApplication.shared.yieldActivation(to: running)
        running.activate()
        // One that was only just opened comes forward by itself, once it has started.
        if await arrives(app.pid, within: running.isFinishedLaunching ? 0.5 : 10) { return true }
        // macOS may ignore that from an app that is not in front itself. Opening a running app is
        // what a click on its Dock icon asks for, and that is honoured.
        guard !Task.isCancelled, let bundle = running.bundleURL else { return false }
        _ = try? await NSWorkspace.shared.openApplication(at: bundle, configuration: NSWorkspace.OpenConfiguration())
        return await arrives(app.pid, within: 0.5)
    }

    private func isFront(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

    private func arrives(_ pid: pid_t, within seconds: Double) async -> Bool {
        await Self.settles(NSWorkspace.didActivateApplicationNotification, from: NSWorkspace.shared.notificationCenter, within: seconds) { self.isFront(pid) }
    }

    /// Whether `done` holds, waiting for it up to `seconds` and looking again at every `name` that `center` posts.
    static func settles(_ name: Notification.Name, from center: NotificationCenter, within seconds: Double,
                        _ done: @escaping @MainActor () -> Bool) async -> Bool {
        if done() { return true }
        // Listening begins here and now, before anything can be missed.
        let news = AsyncStream<Void> { continuation in
            nonisolated(unsafe) let token = center.addObserver(forName: name, object: nil, queue: nil) { _ in continuation.yield() }
            continuation.onTermination = { _ in center.removeObserver(token) }
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { for await _ in news where await done() { return } }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)) }
            await group.next()
            group.cancelAll()
        }
        return done()
    }

    /// The island gives the keyboard back when it is told to; his windows get half a second to let go of it.
    func freeKeyboard() async -> Bool {
        willAct()
        return await Self.settles(NSWindow.didResignKeyNotification, from: .default, within: 0.5) { NSApplication.shared.keyWindow == nil }
    }

    func runningApps() -> [HandsApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && !$0.isTerminated && $0.processIdentifier != getpid() }
            .map(HandsApp.init)
    }

    func quit(_ app: HandsApp) -> Bool {
        guard app.pid != getpid(), let running = NSRunningApplication(processIdentifier: app.pid) else { return false }
        return running.terminate()
    }

    func open(_ place: OpenPlace) async throws -> HandsApp? {
        let unopened = HandsError(tr("I couldn't open that.", "Мне не удалось это открыть."))
        let configuration = NSWorkspace.OpenConfiguration()
        let opened: NSRunningApplication
        do {
            switch place {
            case .url(let text):
                guard let url = URL(string: text) else { throw unopened }
                opened = try await NSWorkspace.shared.open(url, configuration: configuration)
            case .path(let path):
                let url = URL(fileURLWithPath: path)
                opened = try await path.lowercased().hasSuffix(".app")
                    ? NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                    : NSWorkspace.shared.open(url, configuration: configuration)
            }
        } catch {
            throw unopened
        }
        return opened.processIdentifier == getpid() ? nil : HandsApp(opened)
    }

    /// Asks the system, which may have to wait for a disk: off the main thread.
    func opener(of path: String) async -> HandsOpener? {
        await offMain {
            let url = URL(fileURLWithPath: path)
            guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
            let file = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isAliasFileKey])
            let folder = file?.isDirectory == true && file?.isPackage == false
            let kind = folder ? UTType.folder : UTType(filenameExtension: url.pathExtension)
            // An alias opens whatever it points at, whatever its own name says.
            let usual = file?.isAliasFile == false && kind.flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } == app
            return HandsOpener(name: app.deletingPathExtension().lastPathComponent, usual: usual, folder: folder)
        }
    }

    func locateApp(_ name: String) async -> String? {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> (name: String, value: String)? in
            guard let name = app.localizedName, let url = app.bundleURL, url.pathExtension == "app" else { return nil }
            return (name, url.path)
        }
        let home = NSHomeDirectory()
        return await offMain { Self.locate(name, home: home, running: running) }
    }

    /// Reads the app folders, so it runs off the main thread.
    // ponytail: the usual folders and whatever is running; add a Spotlight query when apps kept elsewhere matter.
    private nonisolated static func locate(_ said: String, home: String, running: [(name: String, value: String)]) -> String? {
        func bare(_ name: String) -> String { name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name }
        let name = bare(said)
        let apps = InstalledApps.scan(InstalledApps.roots(home: home))
        if let path = AppMatch.pick(name, among: apps) { return path }
        let core = "/System/Library/CoreServices/\(name).app"   // Finder and friends
        if !name.contains("/"), FileManager.default.fileExists(atPath: core) { return core }
        // Under the name the Finder shows, which follows the user's language.
        let shown = apps.map { (name: bare(FileManager.default.displayName(atPath: $0.value)), value: $0.value) }
        return AppMatch.pick(name, among: shown) ?? AppMatch.pick(name, among: running)
    }

    func clipboard(reading: Bool) async -> HandsClipboard { await Self.clipboard(.general, reading: reading) }

    static func clipboard(_ board: NSPasteboard, reading: Bool) async -> HandsClipboard {
        // A copied file brings its name along as text. The kinds alone are no secret: asking for them tells nobody.
        let kinds = board.pasteboardItems?.flatMap(\.types) ?? []
        let isText = kinds.contains(.string) && !kinds.contains { [.fileURL, .tiff, .png].contains($0) }
        let clip = HandsClipboard(change: board.changeCount, isText: isText), name = board.name
        // Where macOS would first ask the user whether he may read it, its question would come up right before his.
        if #available(macOS 15.4, *), board.accessBehavior != .alwaysAllow { return clip }
        guard reading, isText else { return clip }
        // The app it was copied in may be asked for it only now, and be slow or hang.
        let text = await withLimit(1) { await offMain { NSPasteboard(name: name).string(forType: .string) } }
        return HandsClipboard(change: clip.change, isText: true, text: text ?? nil)
    }

    // MARK: - Looking

    func elements(of app: HandsApp, toShow: Bool) async -> HandsScreen {
        guard app.pid != getpid(), AXIsProcessTrusted() else { return HandsScreen() }
        return await reader.elements(of: app, toShow: toShow, display: display)
    }

    func frame(of element: Int) async -> CGRect? { await reader.frame(of: element) }

    func inspect(at point: CGPoint?) async -> HandsTarget? {
        guard AXIsProcessTrusted() else { return nil }
        return await reader.inspect(at: point, owner: point.map(owner(at:)) ?? NSWorkspace.shared.frontmostApplication.map(HandsApp.init))
    }

    /// Read off the windows on screen: the app itself still names the field that had the keyboard before.
    func openMenu() async -> HandsTarget? {
        guard let menu = othersWindows().first(where: { $0.layer == Int(CGWindowLevelForKey(.popUpMenuWindow)) }) else { return nil }
        let there = await inspect(at: CGPoint(x: menu.frame.midX, y: menu.frame.midY))
        // Other things can float as high as a menu. One that does not say what it is, is taken for one, but has no `element`.
        return there?.role?.hasPrefix("AXMenu") == false ? nil : HandsTarget(role: "AXMenuItem", app: there?.app, appID: there?.appID, element: there?.element)
    }

    func inspect(element id: Int) async -> HandsTarget? { await reader.inspect(id) }
    func hasKeyboard(element id: Int) async -> Bool { await reader.hasKeyboard(id) }
    func clickSpot(of element: Int) async throws -> CGPoint? { try await reader.clickSpot(of: element) }
    func defaultButton() async -> HandsTarget? { await reader.defaultButton(front: frontApp()) }

    func screenshot(region: CGRect?, side: Int) async throws -> HandsShot {
        try await ScreenCapture.jpeg(region: region, side: side)
    }

    // MARK: - Showing

    func circle(_ ring: HandsRing, _ text: String, stays: Bool) async {
        let display = self.display, line = RingGeometry.ring(around: ring.frame, on: display), inMenu = ring.element?.role == "AXMenuItem"
        (pointing, last) = (true, stays ? ring : nil)
        drop.show()   // it left with the last ring
        await drop.glide(to: RingGeometry.tip(at: line, on: display, inMenu: inMenu))
        guard !Task.isCancelled else { return }
        let ring = RingGeometry.flip(line, screenHeight: display.height)
        self.ring.show(ring)
        drop.say(text, ring: ring, inMenu: inMenu)
    }

    /// The drop goes with the ring: under it there may be the menu that has just opened.
    func uncircle(pressed: Bool) {
        last = nil
        ring.hide(pressed: pressed)
        drop.hide()
    }

    /// The last ring stands until its fate takes it away, another app comes forward or the display changes; for five minutes at most.
    private func linger(_ ring: HandsRing) {
        let front = frontApp(), display = self.display
        lingering = Task { [weak self] in
            let until = ContinuousClock.now + .seconds(HandsLimits.taskSeconds)
            var ring = ring, fate: HandsRing.Fate?
            // ponytail: polled, only while it is up.
            while fate == nil, ContinuousClock.now < until, let self, frontApp() == front, self.display == display {
                fate = await ring.fate(on: self) { Date() }
                try? await Task.sleep(for: .seconds(fate == nil ? HandsLimits.showPoll : 0))
                if Task.isCancelled { return }
            }
            self?.leave(pressed: fate == .pressed || fate == .written)
        }
    }

    /// Nothing of his is left on the screen.
    private func leave(pressed: Bool = false) {
        lingering?.cancel()
        (lingering, last) = (nil, nil)
        monitor.stop()
        reader.rest()
        drop.hide()
        guard pointing else { return }
        ring.hide(pressed: pressed)
        pointing = false
    }

    // MARK: - Acting

    func point(at point: CGPoint) async { await drop.glide(to: point) }

    func hover(at point: CGPoint) { try? input.move(to: point) }

    func focus(element id: Int, at place: TextPlace) async throws { try await reader.focus(id, at: place) }

    func perform(_ action: HandsAction, in app: HandsApp?) async throws {
        if let reason = Self.refusal(of: action, windows: NSApplication.shared.windows, screenHeight: display.height) { throw HandsError(reason) }
        switch action {
        case .click(let at, let button, let count, let modifiers):
            try await input.click(at: at, button: button, count: count, modifiers: modifiers)
        case .move(let to):
            try input.move(to: to)
        case .drag(let from, let to, let modifiers):
            async let arrived: Void = drop.glide(to: to)   // the drop travels with the drag
            try await input.drag(from: from, to: to, modifiers: modifiers)
            await arrived
        case .scroll(let at, let direction, let amount, let modifiers):
            try await input.scroll(at: at ?? pointer, direction: direction, amount: amount, modifiers: modifiers)
        case .type(let text), .typeInto(_, let text, _):   // the element has the keyboard by now
            let intoText = await reader.startWriting()
            try await whileInFront(app) { try await self.input.type(text, intoText: intoText, while: self.reader.stillWriting) }
        case .key(let combo, let repeats):
            try await whileInFront(app) { try await self.input.key(combo, repeats: repeats) }
        case .holdKey(let combo, let seconds):
            try await whileInFront(app) { try await self.input.hold(combo, seconds: seconds) }
        case .pressElement(let id):
            try await reader.press(id)
        default: break   // nothing for the pointer, the keyboard or an element
        }
    }

    /// Keys go to whatever has the keyboard, and the user can bring another app there at any moment, in the middle of a long
    /// text too, or click into one of Tishka's own windows: from then on nothing more is sent. Nor is it once a key has come
    /// back to Tishka, which happens with none of his windows having the keyboard as well (`NSApplication.freeKeys`).
    private func whileInFront(_ app: HandsApp?, _ keys: @escaping @MainActor () async throws -> Void) async throws {
        let news = [(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification), (.default, NSWindow.didBecomeKeyNotification),
                    (.default, UserMonitor.sawHisKey)]
        let monitor = monitor
        monitor.keys = UserMonitor.Keys()
        let lost = {
            // The next ones find the way. If he has a window with the keyboard, the user has just gone there, and may keep it.
            if NSApplication.shared.keyWindow == nil { NSApplication.shared.freeKeys() }
            return HandsError("the keys did not get to the app: the system gave them to \(AppInfo.name) instead", partly: monitor.keys.arrived > 0)
        }
        do {
            try await Self.send(keys, unless: news) { monitor.keys.lost > 0 || NSApplication.shared.keyWindow != nil || app.map { !self.isFront($0.pid) } == true }
        } catch is HandsError where monitor.keys.lost > 0 { throw lost() }
        // The first of them may still be on its way.
        if monitor.isListening { _ = await Self.settles(UserMonitor.sawHisKey, from: .default, within: 0.25) { monitor.keys != UserMonitor.Keys() } }
        if monitor.keys.lost > 0 { throw lost() }
    }

    /// Sends `keys` until `elsewhere` holds. It is asked before the first of them and at each of the `news`.
    static func send(_ keys: @escaping @MainActor () async throws -> Void, unless news: [(NotificationCenter, Notification.Name)],
                     _ elsewhere: @escaping @MainActor () -> Bool) async throws {
        let sending = Task { try await keys() }
        let look: @MainActor () -> Void = { if elsewhere() { sending.cancel() } }
        let tokens = news.map { center, name in (center, center.addObserver(forName: name, object: nil, queue: nil) { _ in MainActor.assumeIsolated(look) }) }
        defer { for (center, token) in tokens { center.removeObserver(token) } }
        look()   // nothing has gone out yet: `sending` begins when this waits for it
        let began = !sending.isCancelled
        do {
            try await withTaskCancellationHandler { try await sending.value } onCancel: { sending.cancel() }
        } catch is CancellationError where !Task.isCancelled {
            throw HandsError("something else has the keyboard now, so the keys, or the rest of them, were not sent; look again first", partly: began)
        }
    }

    /// He works in other apps only. A click on his own island would be Tishka operating Tishka; screenshots leave his
    /// windows out, so the model cannot know they are there. Returns why not, for the model to read.
    // ponytail: any of his windows at the point counts, even one behind another app's; compare window order if a settings window left open gets in the way.
    static func refusal(of action: HandsAction, windows: [NSWindow], screenHeight: CGFloat) -> String? {
        let points: [CGPoint] = switch action {
        case .click(let at, _, _, _): [at]
        case .drag(let from, let to, _): [from, to]
        default: []
        }
        let spots = points.map { CGPoint(x: $0.x, y: screenHeight - $0.y) }   // AppKit counts from the bottom
        guard windows.contains(where: { $0.isVisible && !$0.ignoresMouseEvents && spots.contains(where: $0.frame.contains) }) else { return nil }
        return "\(AppInfo.name)'s own window covers that point (screenshots leave it out); use press_element or a keyboard shortcut instead"
    }

    // MARK: - A task's beginning and end

    var user: HandsUser {
        var user = monitor.user
        user.writing = isWriting()
        return user
    }

    func begin(onStop: @escaping @MainActor () -> Void, onAct: @escaping @MainActor () -> Void) {
        leave()
        drop.show(at: pointer)
        monitor.start(onStop)
        monitor.onAct = onAct
    }

    func end() {
        // A quick command begins nothing here, but it has scrolled what the ring of the task before it is round.
        if let last, lingering == nil { linger(last) } else { leave() }
    }

    func say(_ text: String) {
        drop.say(text)
    }
}

extension HandsApp {
    init(_ app: NSRunningApplication) {
        self.init(name: app.localizedName ?? app.bundleIdentifier ?? "?", bundleID: app.bundleIdentifier, pid: app.processIdentifier)
    }
}
