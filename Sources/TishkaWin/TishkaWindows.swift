#if os(Windows)
import Foundation
import TishkaCore
import WinSDK

/// Tishka on Windows: makes every part and connects them, as `Tishka` does on the Mac. He shows what the coding sessions do, says
/// when one needs you, and leads back to its window. Everything he knows comes from the hooks.
@MainActor final class TishkaWindows {
    private let settings: SettingsStore, island: Island, shell = Shell(), window: IslandWindow, server: EventServer
    private let chimes = Chimes()
    private var claudeCode: (found: Bool, version: String?) = (true, nil)
    /// Why no hook can reach him; nil when they can.
    private var deaf: String?
    private var working = false

    init(settings: SettingsStore) {
        self.settings = settings
        let island = Island(stateFile: Paths.state)
        self.island = island
        window = IslandWindow(island: island, settings: settings)
        server = EventServer { events in Mailbox.post { events.forEach(island.post) } }
    }

    func start() {
        let isNew = !FileManager.default.fileExists(atPath: Paths.home.path)
        Log.open()
        Log.info("\(AppInfo.name) \(AppInfo.version) on \(ProcessInfo.processInfo.operatingSystemVersionString)")
        connect()
        listen()
        askClaudeCode()
        if isNew { greet() }
        if settings.isBroken {
            let file = Paths.shown(Paths.settings.path)
            island.post(IslandEvent(text: tr("\(file) is not valid JSON", "\(file): некорректный JSON"), icon: .exclamation))
        }
    }

    func run() { shell.run() }

    private func greet() { island.post(IslandEvent(mood: .dance, text: tr("Hi! I live up here", "Привет! Я живу здесь"))) }

    private func connect() {
        window.settle()
        var effects = IslandEffects()
        effects.focusSession = { [island] _, app in island.answerClick(found: SessionWindow.bringForward(app)) }
        effects.openURL = { Self.open($0) }
        effects.chime = { [chimes] in chimes.play($0) }
        effects.showMenu = { [unowned self] in Mailbox.post { self.showMenu() } }   // not from inside the island's own pass
        // The island says after each of its passes when it needs the next: so this is also when there may be something new to show.
        effects.schedule = { [unowned self] in
            shell.wake(at: $0)
            window.update()
            keepAwake()
        }
        island.effects = effects
        shell.onAlarm = { [island] in island.tick() }
        shell.onClock = { [island] in island.tick() }
        shell.onDisplay = { [window] in window.settle() }
        shell.onMenu = { [unowned self] in showMenu() }
        shell.onChoice = { [unowned self] in perform($0) }
        shell.onCalled = { [unowned self] in
            settings.update { $0.hidden = false }
            greet()
        }
        shell.onEnd = { [unowned self] in end() }
        settings.observe { [unowned self] in follow($1, after: $0) }
        follow(settings.value, after: nil)
    }

    private func follow(_ new: Settings, after old: Settings?) {
        island.showSessions = new.sessions
        island.sounds = new.sounds
        if old?.look != new.look { shell.showIcon(Self.icon(new.look)) }
        if old?.hidden != new.hidden { new.hidden ? window.hide() : window.show() }
        island.tick()   // what is on show, in the new language and the new look
        keepAwake()
    }

    /// Opens his ear for the hooks. Away from the main thread: another copy may have to be waited for.
    private func listen() {
        let server = server
        DispatchQueue.global().async {
            let why: String?
            do { try server.start(); why = nil } catch { why = "\(error)" }
            Mailbox.post { self.deaf = why }
        }
    }

    private func askClaudeCode() {
        DispatchQueue.global().async {
            let found = ClaudeCode.executable != nil, version = ClaudeCode.installedVersion()
            Mailbox.post { self.claudeCode = (found, version) }
        }
    }

    /// The computer does not fall asleep by itself while a coding session works. The display may.
    private func keepAwake() {
        let wanted = island.anySessionWorking && settings.value.awake
        guard wanted != working else { return }
        working = wanted
        SetThreadExecutionState(DWORD(0x8000_0000) | (wanted ? 1 : 0))   // ES_CONTINUOUS, ES_SYSTEM_REQUIRED
    }

    /// Everything that must not be lost. Windows may end him right after it.
    private func end() {
        server.stop()
        island.flush()
        Log.flush()
    }

    // MARK: The menu

    private func showMenu() {
        var state = MenuState()
        state.settings = settings.value
        state.hooks = MenuState.Hooks(claudeVersion: claudeCode.version, deaf: deaf)
        state.claudeFound = claudeCode.found
        (state.sessions, state.summary) = island.sessions
        state.islandVisible = !settings.value.hidden
        state.loginItem = SignIn.isOn ? .on : .off
        if claudeCode.version == nil { askClaudeCode() }
        listen()   // nothing to do, unless his folder has been thrown away since
        shell.show(buildWindowsMenu(state))
    }

    private func perform(_ action: MenuAction) {
        switch action {
        case .connectHooks:
            let version = claudeCode.version
            changeHooks(tr("Connected to Claude Code", "Claude Code подключён")) { try HooksInstaller.install(claudeVersion: version) }
        case .disconnectHooks: changeHooks(tr("Disconnected from Claude Code", "Claude Code отключён")) { try HooksInstaller.uninstall() }
        case .openTile(let id): island.handle(.openTile(id))
        case .setting(let change):
            if case .language(let id) = change { L10n.language = L10n.resolve(id) }
            settings.update { change.apply(to: &$0) }
        case .launchAtLogin(let on): SignIn.set(on)
        case .open(let link): Self.open(link)
        case .showLog:
            Log.flush()
            Self.open(file: Paths.log)
        case .dance: island.post(IslandEvent(mood: .dance))
        case .showIsland(let on): settings.update { $0.hidden = !on }
        case .quit:
            window.hide()
            shell.removeIcon()
            end()
            shell.leave()
        // `buildWindowsMenu` offers none of these.
        case .toggleHandsFree, .openChat, .ask, .music, .toggleMic, .focus, .openKeys, .allow, .chooseLook, .reportProblem, .reopen: break
        }
    }

    private func changeHooks(_ done: String, _ change: @escaping @Sendable () throws -> HooksInstaller.Outcome) {
        DispatchQueue.global().async {
            let failure: String?
            do { _ = try change(); failure = nil } catch {
                Log.error("hooks: settings not changed (\(Mirror(reflecting: error).children.first?.label ?? "unknown"))")
                failure = "\(error)"
            }
            Mailbox.post {
                self.island.post(failure.map { IslandEvent(text: $0, icon: .exclamation) } ?? IslandEvent(text: done, icon: .check))
            }
        }
    }

    // MARK: The system

    /// Opens a web page in the user's browser, and nothing else.
    private static func open(_ link: String) {
        guard let url = URL(string: link), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), url.host?.isEmpty == false else { return }
        "open".wide { verb in _ = link.wide { ShellExecuteW(nil, verb, $0, nil, nil, SW_SHOWNORMAL) } }
    }

    private static func open(file: URL) {
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        // By name: nothing need be registered for `.log`.
        "notepad.exe".wide { app in _ = "\"\(file.path)\"".wide { ShellExecuteW(nil, nil, app, $0, nil, SW_SHOWNORMAL) } }
    }

    /// He himself, in the look he wears, as an icon.
    private static func icon(_ look: MascotLook) -> HICON? {
        let side = Int(GetSystemMetrics(SM_CXSMICON)), frame = MascotFrame(time: 4000, mood: .idle, moodStart: 0, look: look)
        let height = Double(side) / look.form.aspect   // a pair of eyes is twice as wide as it is high
        let sheet = Raster(width: side, height: side)
        sheet.draw(Mascot.draw(frame, size: height), origin: CGPoint(x: 0, y: (Double(side) - height) / 2), scale: 1)
        guard let color = Bitmap(width: side, height: side) else { return nil }
        _ = color.pixels.update(from: sheet.packed())
        guard let picture = color.takeHandle() else { return nil }
        defer { DeleteObject(picture) }
        let mask = CreateBitmap(Int32(side), Int32(side), 1, 1, nil)
        defer { DeleteObject(mask) }
        var info = ICONINFO(fIcon: true, xHotspot: 0, yHotspot: 0, hbmMask: mask, hbmColor: picture)
        return CreateIconIndirect(&info)
    }
}

/// Starting with Windows: the user's own list in the registry, which its Settings show too.
enum SignIn {
    private static let list = "Software\\Microsoft\\Windows\\CurrentVersion\\Run"
    private static var command: String { "\"\(TishkaProgram.app.path.replacingOccurrences(of: "/", with: "\\"))\"" }

    static var isOn: Bool {
        list.wide { list in AppInfo.name.wide { RegGetValueW(HKEY_CURRENT_USER, list, $0, DWORD(RRF_RT_REG_SZ), nil, nil, nil) == ERROR_SUCCESS } }
    }

    static func set(_ on: Bool) {
        let status = list.wide { list in
            AppInfo.name.wide { name in
                on ? command.wide { RegSetKeyValueW(HKEY_CURRENT_USER, list, name, DWORD(REG_SZ), $0, DWORD((command.utf16.count + 1) * 2)) }
                   : RegDeleteKeyValueW(HKEY_CURRENT_USER, list, name)
            }
        }
        if status != ERROR_SUCCESS { Log.error("sign-in: \(status)") }
    }
}

/// The island's three sounds. Windows plays a file out of memory, which has to stay there until it is over.
@MainActor private final class Chimes {
    private var files: [Chime: UnsafeMutableBufferPointer<UInt8>] = [:]

    func play(_ chime: Chime) {
        let file = files[chime] ?? {
            let bytes = ChimeSynth.wave(chime), kept = UnsafeMutableBufferPointer<UInt8>.allocate(capacity: bytes.count)
            _ = kept.initialize(from: bytes)
            files[chime] = kept   // for good: there are three
            return kept
        }()
        PlaySoundW(UnsafeRawPointer(file.baseAddress!).assumingMemoryBound(to: WCHAR.self), nil, DWORD(SND_MEMORY | SND_ASYNC | SND_NODEFAULT))
    }
}
#endif
