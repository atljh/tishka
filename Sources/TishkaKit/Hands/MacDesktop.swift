import AppKit
import ApplicationServices
import TishkaCore

/// The Mac as Tishka's hands use it: what is in front, what is on screen, the keyboard and the
/// pointer. Nothing here decides anything: `HandsEngine` and its gate have said yes before any of
/// it is called. The one rule kept here is the one only this side can see: he never acts on his
/// own windows.
@MainActor final class MacDesktop: HandsDesktop {
    private let input: NativeInput
    private let reader = AccessibilityReader()
    /// Made for the first task: at rest he keeps no windows of his own.
    private lazy var drop = DropCursor()
    private let esc = EscMonitor()
    /// The last list read, to point the drop at an element being pressed.
    private var listed = HandsScreen()

    init(input: NativeInput) { self.input = input }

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

    /// The app of the frontmost ordinary window that is not Tishka's. While his chat has the keyboard
    /// the task is still about the app behind it.
    func frontApp() -> HandsApp? {
        othersWindows().lazy.filter { $0.layer == 0 }.compactMap { NSRunningApplication(processIdentifier: $0.pid) }.first.map(HandsApp.init)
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
        if await arrives(app.pid) { return true }
        // macOS may ignore that from an app that is not in front itself. Opening a running app is
        // what a click on its Dock icon asks for, and that is honoured.
        guard let bundle = running.bundleURL else { return false }
        _ = try? await NSWorkspace.shared.openApplication(at: bundle, configuration: NSWorkspace.OpenConfiguration())
        return await arrives(app.pid)
    }

    private func isFront(_ pid: pid_t) -> Bool { NSWorkspace.shared.frontmostApplication?.processIdentifier == pid }

    /// Whether `pid` is the app in front, after waiting up to half a second for it to get there.
    private func arrives(_ pid: pid_t) async -> Bool {
        if isFront(pid) { return true }
        await withTaskGroup(of: Void.self) { group in
            group.addTask {
                let activations = NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.didActivateApplicationNotification)
                    .map { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.processIdentifier }
                for await front in activations where front == pid { return }
            }
            group.addTask { try? await Task.sleep(for: .milliseconds(500)) }
            await group.next()
            group.cancelAll()
        }
        return isFront(pid)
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
        HandsClipboard(text: NSPasteboard.general.string(forType: .string) ?? "", change: NSPasteboard.general.changeCount)
    }

    // MARK: - Looking

    func elements(of app: HandsApp) async -> HandsScreen {
        guard app.pid != getpid(), AXIsProcessTrusted() else { return HandsScreen() }
        listed = await reader.elements(of: app, display: display)
        return listed
    }

    func inspect(at point: CGPoint?) async -> HandsTarget? {
        guard AXIsProcessTrusted() else { return nil }
        return await reader.inspect(at: point, front: NSWorkspace.shared.frontmostApplication.map(HandsApp.init), under: point.flatMap(owner(at:)))
    }

    func screenshot(region: CGRect?, longEdge: Int) async throws -> HandsShot {
        try await ScreenCapture.jpeg(region: region, longEdge: longEdge)
    }

    // MARK: - Acting

    func perform(_ input: HandsInput) async throws {
        if let reason = Self.refusal(of: input, keyboardIsOurs: NSApplication.shared.keyWindow != nil,
                                     windows: NSApplication.shared.windows, screenHeight: display.height) {
            throw HandsError(reason)
        }
        switch input {
        case .click(let at, let button, let count, let modifiers):
            try await glide(to: at)
            try await self.input.click(at: at, button: button, count: count, modifiers: modifiers)
        case .move(let to):
            try await glide(to: to)
            try self.input.move(to: to)
        case .drag(let from, let to, let modifiers):
            try await glide(to: from)
            async let arrived: Void = drop.glide(to: to)   // the drop travels with the drag
            try await self.input.drag(from: from, to: to, modifiers: modifiers)
            await arrived
        case .scroll(let at, let direction, let amount, let modifiers):
            try await glide(to: at)
            try await self.input.scroll(at: at, direction: direction, amount: amount, modifiers: modifiers)
        case .type(let text):
            try await self.input.type(text)
        case .key(let combo, let repeats):
            try await self.input.key(combo, repeats: repeats)
        case .hold(let combo, let seconds):
            try await self.input.hold(combo, seconds: seconds)
        case .press(let id):
            try await point(at: id)
            try await reader.press(id)
        case .focus(let id):
            try await point(at: id)
            try await reader.focus(id)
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

    /// The drop goes there first, so the user sees where the click will land.
    private func glide(to point: CGPoint) async throws {
        await drop.glide(to: point)
        try Task.checkCancellation()
    }

    private func point(at element: Int) async throws {
        if listed.elements.indices.contains(element - 1) { try await glide(to: listed.elements[element - 1].center) }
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
