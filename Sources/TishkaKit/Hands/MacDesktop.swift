import AppKit
import ApplicationServices
import TishkaCore

/// The Mac as Tishka's hands use it: what is in front, what is on screen, the keyboard and the
/// pointer. Nothing here decides anything: `HandsEngine` and its gate have said yes before any of
/// it is called. The one rule kept here is the one only this side can see: he never acts on his
/// own windows.
@MainActor final class MacDesktop: HandsDesktop {
    private let input: NativeInput
    /// Asks the island to give the keyboard back.
    private let willAct: @MainActor () -> Void
    private let reader = AccessibilityReader()
    /// Made for the first task: at rest he keeps no windows of his own.
    private lazy var drop = DropCursor()
    private let esc = EscMonitor()

    init(input: NativeInput, willAct: @escaping @MainActor () -> Void = {}) { self.input = input; self.willAct = willAct }

    // MARK: - Permissions

    func permissions() -> SetupState {
        SetupState(accessibility: AXIsProcessTrusted(), screen: CGPreflightScreenCaptureAccess())
    }

    func requestPermissions(_ state: SetupState) {
        // The system's prompts put Tishka in the lists of System Settings, ready to be switched on.
        if !state.accessibility { AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary) }
        if !state.screen { CGRequestScreenCaptureAccess() }
        guard let pane = !state.accessibility ? "Privacy_Accessibility" : !state.screen ? "Privacy_ScreenCapture" : nil,
              let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - Apps

    private var display: CGRect { CGDisplayBounds(CGMainDisplayID()) }
    var screenSize: CGSize { display.size }
    var pointer: CGPoint { CGEvent(source: nil)?.location ?? .zero }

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
                guard let url = URL(string: text), ["http", "https", "mailto"].contains(url.scheme?.lowercased() ?? "") else { throw unopened }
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

    func locateApp(_ name: String) async -> String? {
        let running = NSWorkspace.shared.runningApplications.compactMap { app -> (name: String, value: String)? in
            guard let name = app.localizedName, let url = app.bundleURL, url.pathExtension == "app" else { return nil }
            return (name, url.path)
        }
        let home = NSHomeDirectory()
        return await Task.detached { Self.locate(name, home: home, running: running) }.value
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

    func clipboard() -> HandsClipboard {
        HandsClipboard(text: NSPasteboard.general.string(forType: .string) ?? "", change: clipboardChange)
    }

    var clipboardChange: Int { NSPasteboard.general.changeCount }

    // MARK: - Looking

    func elements(of app: HandsApp) async -> HandsScreen {
        guard app.pid != getpid(), AXIsProcessTrusted() else { return HandsScreen() }
        return await reader.elements(of: app, display: display)
    }

    func inspect(at point: CGPoint?) async -> HandsTarget? {
        guard AXIsProcessTrusted() else { return nil }
        return await reader.inspect(at: point, front: NSWorkspace.shared.frontmostApplication.map(HandsApp.init), under: point.flatMap(owner(at:)))
    }

    func inspect(element id: Int) async -> HandsTarget? { await reader.inspect(id) }

    func screenshot(region: CGRect?, longEdge: Int) async throws -> HandsShot {
        try await ScreenCapture.jpeg(region: region, longEdge: longEdge)
    }

    // MARK: - Acting

    func point(at point: CGPoint) async { await drop.glide(to: point) }

    func perform(_ input: HandsInput) async throws {
        if let reason = Self.refusal(of: input, keyboardIsOurs: NSApplication.shared.keyWindow != nil,
                                     windows: NSApplication.shared.windows, screenHeight: display.height) {
            throw HandsError(reason)
        }
        switch input {
        case .click(let at, let button, let count, let modifiers):
            try await self.input.click(at: at, button: button, count: count, modifiers: modifiers)
        case .move(let to):
            try self.input.move(to: to)
        case .drag(let from, let to, let modifiers):
            async let arrived: Void = drop.glide(to: to)   // the drop travels with the drag
            try await self.input.drag(from: from, to: to, modifiers: modifiers)
            await arrived
        case .scroll(let at, let direction, let amount, let modifiers):
            try await self.input.scroll(at: at, direction: direction, amount: amount, modifiers: modifiers)
        case .type(let text):
            try await whileInFront { try await self.input.type(text) }
        case .key(let combo, let repeats):
            try await whileInFront { try await self.input.key(combo, repeats: repeats) }
        case .hold(let combo, let seconds):
            try await whileInFront { try await self.input.hold(combo, seconds: seconds) }
        case .press(let id):
            try await reader.press(id)
        case .focus(let id):
            try await reader.focus(id)
        }
    }

    /// Keys go to whichever app is in front, and the user can bring another one there in the middle of
    /// a long text or a held key: the rest of them stays unsent.
    private func whileInFront(_ send: @escaping @MainActor () async throws -> Void) async throws {
        let center = NSWorkspace.shared.notificationCenter, front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let sending = Task { try await send() }
        let token = center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: nil) { note in
            if (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier != front { sending.cancel() }
        }
        defer { center.removeObserver(token) }
        do {
            try await withTaskCancellationHandler { try await sending.value } onCancel: { sending.cancel() }
        } catch is CancellationError where !Task.isCancelled {
            throw HandsError("another app came to the front while the keys were going out, so the rest of them did not; look again first")
        }
    }

    /// He works in other apps only. A click on his own island, or keys while one of his windows has
    /// the keyboard, would be Tishka operating Tishka; screenshots leave his windows out, so the
    /// model cannot know they are there. Returns why not, for the model to read.
    // ponytail: any of his windows at the point counts, even one behind another app's; compare window order if a settings window left open gets in the way.
    static func refusal(of input: HandsInput, keyboardIsOurs: Bool, windows: [NSWindow], screenHeight: CGFloat) -> String? {
        func ours(_ point: CGPoint) -> Bool {
            let spot = CGPoint(x: point.x, y: screenHeight - point.y)   // AppKit counts from the bottom
            return windows.contains { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(spot) }
        }
        let covered = "\(AppInfo.name)'s own window covers that point (screenshots leave it out); use press_element or a keyboard shortcut instead"
        switch input {
        case .click(let at, _, _, _): return ours(at) ? covered : nil
        case .drag(let from, let to, _): return ours(from) || ours(to) ? covered : nil
        case .type, .key, .hold:
            return keyboardIsOurs ? "\(AppInfo.name)'s own window has the keyboard, so the keys would go to \(AppInfo.name); look again first" : nil
        case .move, .scroll, .press, .focus: return nil
        }
    }

    // MARK: - A task's beginning and end

    func begin(onStop: @escaping @MainActor () -> Void) {
        drop.show(at: pointer)
        esc.start(onStop)
    }

    func end() {
        esc.stop()
        drop.hide()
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
