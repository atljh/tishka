import AppKit
import Observation
import TishkaCore

/// The app: makes every part, connects them to one another, and starts them. What happens when is decided by
/// the island and the features; this only carries it from one to the other.
@MainActor final class Tishka: NSObject, NSApplicationDelegate {
    private let settings: SettingsStore
    let island: Island
    let window: IslandWindowController
    private let looks: LookWindow
    private let ambient: Ambient
    private let scanner: AgentScanner
    private let claude: ClaudeWatch
    let keepAwake: KeepAwake
    private let mic = MicMute()
    private let router: LLMRouter
    private let brain: Brain
    let hands: Hands
    let voice: Voice
    private let server: EventServer
    private let hotKeys: HotKeys
    /// It was the chat that had him listen without hands.
    private var listensForChat = false
    /// The key for the chat that the island names.
    private var namedKey: HotKey?
    private let chimes = Chimes()
    private var status: StatusItem?
    private var privacy: PermissionWatch?
    /// Rings when the island next has something to do by the clock.
    private var alarm: Timer?
    /// What each brain said when it was last asked: asking takes time, and a menu cannot wait.
    private var brains: [LLMCapabilities] = []
    private var asking: Task<Void, Never>?
    /// The same for Claude Code itself: whether there is a `claude`, and its version.
    private var claudeCode: (found: Bool, version: String?) = (true, nil)
    /// Why no hook can reach him; nil when they can.
    private var deaf: String?
    /// His hands' question can be answered from the keyboard now.
    private var confirming = false

    /// - Parameters: tests bring a file, keys and a panel of their own.
    init(settings: SettingsStore, stateFile: URL = Paths.state, hotKeys: HotKeys? = nil, panel: IslandPanel? = nil) {
        self.settings = settings
        self.hotKeys = hotKeys ?? HotKeys()
        let island = Island(stateFile: stateFile)
        self.island = island
        let window = IslandWindowController(island: island, settings: settings, panel: panel ?? IslandPanel())
        self.window = window
        looks = LookWindow(settings: settings)
        ambient = Ambient(island: island, settings: settings)
        scanner = AgentScanner(settings: settings) { island.post($0) }
        let hooks = HookMapper()
        let claude = ClaudeWatch(settings: settings) {
            hooks.listSays($0)
            island.post($0)
        }
        self.claude = claude
        keepAwake = KeepAwake(settings: settings)
        router = LLMRouter(settings: settings, keys: KeyStore(), onDevice: OnDeviceModel.client())
        brain = Brain(llm: router, island: island)
        hands = Hands(island: island, llm: router, willAct: window.releaseKeyboard, stepAside: window.stepAside, isWriting: { window.isWriting })
        voice = Voice(island: island, settings: settings, chat: brain, llm: router)
        voice.ahead = { [hands] in hands.ahead($0) }
        voice.early = { [brain] in brain.early($0) }
        server = EventServer(mapper: hooks) { events in
            // A queue rather than a task for each: what happened first is shown first.
            DispatchQueue.main.async { MainActor.assumeIsolated { events.forEach { island.post(claude.heard($0)) } } }
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isNew = !FileManager.default.fileExists(atPath: Paths.home.path)   // the log makes the folder
        Log.open()
        Log.info("\(AppInfo.name) \(AppInfo.version) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        connect()
        status = StatusItem(state: { [unowned self] in menu() }, perform: { [unowned self] in perform($0) })
        hotKeys.register(.handsFree) { [unowned self] in toggleHandsFree() }
        hotKeys.register(.chatToo) { [unowned self] in toggleChat() }
        takeChatKey()
        // Where the user gives ⌃Space away, or takes it back.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didDeactivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == "com.apple.systempreferences" else { return }
            MainActor.assumeIsolated { self?.takeChatKey() }
        }
        hotKeys.register(.micMute) { [unowned self] in toggleMic() }
        privacy = Permissions.watch { [unowned self] in permissionsChanged() }
        permissionsChanged()
        Task { await listen() }
        askClaudeCode()
        ambient.start()
        scanner.start()
        claude.start()
        voice.start()
        askBrains()
        if isNew { greet() }
        if settings.isBroken {
            let file = Paths.shown(Paths.settings.path)
            island.chatNotice(tr("\(file) is not valid JSON, so I go by the defaults. If you change something in the menu, your file is kept beside it as settings.json.broken.",
                                 "\(file): некорректный JSON, поэтому всё по умолчанию. Если что-то поменять в меню, ваш файл останется рядом как settings.json.broken."))
        }
    }

    /// Connects the parts to one another, and starts none of them.
    func connect() {
        connectIsland()
        brain.ambientMood = { [ambient] in ambient.mood }
        brain.hands = hands
        hands.musicControl = { [ambient] in
            guard let command = MusicCommand(rawValue: $0) else { return nil }
            return await ambient.music(command, of: $1)?.name
        }
        // Held, not watched: the app in front must not get it as well. In a terminal it would stop Claude Code.
        voice.holdEscape = { [unowned self] on in
            for key in HotKey.dropDictation {
                if on { hotKeys.register(key, exclusive: true) { [unowned self] in voice.cancelDictation() } } else { hotKeys.unregister(key) }
            }
        }
        mic.onChange = { [unowned self] in island.post(mic.state.event) }
        // Timers do not count the time asleep, and go off when they were to by the clock of that time.
        for (center, name) in [(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification), (.default, .NSSystemClockDidChange)] {
            center.addObserver(forName: name, object: nil, queue: .main) { [island] _ in MainActor.assumeIsolated { _ = island.tick() } }
        }
        window.onVisible = { [unowned self] in
            holdConfirmKeys()
            if !window.isVisible { voice.away(true) }   // he does not listen out of sight
        }
        settings.observe { [unowned self] in follow($1, after: $0) }
        follow(settings.value, after: nil)
        followWork()
    }

    /// Opened again while he runs: whoever does that is looking for him.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        settings.update { $0.hidden = false }
        greet()
        return false
    }

    private func greet() { island.post(IslandEvent(mood: .dance, text: tr("Hi! I live up here", "Привет! Я живу здесь"))) }

    /// Opens his ear for the hooks. Away from the main thread: another copy may have to be waited for.
    private func listen() async {
        deaf = await offMain { [server] () -> String? in
            do { try server.start(); return nil } catch { return "\(error)" }   // the log has it from the server
        }
    }

    /// A key his hands hold down is let go first: the Mac would go on taking it for pressed.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard hands.isBusy else { return .terminateNow }
        hands.stop()
        Task {
            for _ in 0..<50 where hands.isBusy { try? await Task.sleep(for: .milliseconds(20)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        voice.cancel()
        hotKeys.unregisterAll()
        server.stop()
        island.flush()   // after the last event
        Log.flush()
    }

    // MARK: The island

    private func connectIsland() {
        var effects = IslandEffects()
        effects.focusSession = { [island, claude] id, app in
            Task {
                var found = await claude.open(id)
                if !found { found = AppFocus.activate(bundleID: app, term: app) }
                island.answerClick(found: found)
            }
        }
        effects.focusApp = { [island] in island.answerClick(found: AppFocus.activate(appNamed: $0)) }
        effects.openURL = { AppShell.open($0) }
        effects.openPermissions = { Permissions.openFirstMissing($0) }
        effects.answerConfirm = { [hands] in hands.answer($0, approved: $1) }
        effects.stopHands = { [hands] in hands.stop() }
        effects.sendChat = { [brain] in brain.send($0, onText: nil, onEnd: nil) }
        effects.stopReply = { [brain] in brain.cancel() }
        effects.talk = { [voice] in voice.talk() }
        effects.cancelVoice = { [voice] in voice.cancel() }
        effects.session = { [unowned self] in chatStays($0) }
        effects.switchVoice = { [unowned self] in switchVoice() }
        effects.stopHandsFree = { [voice] in if voice.handsFree { voice.toggleHandsFree() } }
        effects.toggleMusic = { [ambient] in Task { await ambient.music(ambient.track?.playing == true ? .pause : .play) } }
        effects.chime = { [chimes] in chimes.play($0) }
        effects.holdConfirmKeys = { [unowned self] in
            confirming = $0
            holdConfirmKeys()
        }
        // Not from inside the island's own pass, nor from a block of the main queue: a menu runs the main loop until it closes,
        // and in such a block that serves no other. Everything else of him would stand still, and Quit wait for ever.
        effects.showMenu = { [unowned self] in RunLoop.main.perform { MainActor.assumeIsolated { self.status?.popUp() } } }
        effects.schedule = { [unowned self] in wake(at: $0) }
        island.effects = effects
    }

    /// ⌘↩ allows only what is on the screen.
    private func holdConfirmKeys() {
        hotKeys.holdConfirmKeys(confirming && window.isVisible) { [island] in island.handle(.answer($0)) }
    }

    private func wake(at date: Date?) {
        alarm?.invalidate()
        alarm = date.map { date in
            // A hair late rather than a hair early: early would only set it again.
            let timer = Timer(fire: date.addingTimeInterval(0.005), interval: 0, repeats: false) { [island] _ in
                MainActor.assumeIsolated { _ = island.tick() }
            }
            timer.tolerance = min(max(date.timeIntervalSinceNow * 0.02, 0), 0.5)
            RunLoop.main.add(timer, forMode: .common)   // an open menu must not stop his clock
            return timer
        }
    }

    /// The Mac stays awake while a coding session works.
    private func followWork() {
        withObservationTracking { keepAwake.update(working: island.anySessionWorking) } onChange: { [weak self] in
            Task { @MainActor in self?.followWork() }
        }
    }

    // MARK: Settings and permissions

    private func follow(_ new: Settings, after old: Settings?) {
        island.showSessions = new.sessions
        island.sounds = new.sounds
        if old?.hidden != new.hidden { new.hidden ? window.hide() : window.show() }
        if let old, old.language != new.language { island.tick() }   // what is on show, in the new language
        if let old, old.chatKey != new.chatKey { takeChatKey() }
        if let old, (old.provider, old.localURL, old.localFast) != (new.provider, new.localURL, new.localFast) { askBrains() }
        if let old, new.meetings, !old.meetings { Task { await Permissions.allow(.calendar) } }
        if let old, new.meetings, new.cameraCheck, !old.cameraCheck { Task { await Permissions.allow(.camera) } }
    }

    private func permissionsChanged() {
        let talks = Permissions.status(.microphone) == .granted && Permissions.status(.speech) == .granted
        window.hints = IslandHints(handsFree: talks, dictation: talks && Permissions.status(.accessibility) == .granted, chat: chatKey)
        ambient.refreshMeetings()
    }

    /// Read when it matters: the command line changes it too.
    private var connection: MenuState.Hooks { MenuState.Hooks(claudeVersion: claudeCode.version, deaf: deaf) }

    private func askClaudeCode() {
        Task { claudeCode = await offMain { (ClaudeCode.executable != nil, ClaudeCode.installedVersion()) } }
    }

    // MARK: The menu

    private func menu() -> MenuState {
        var state = MenuState(reading: settings.value)
        state.hooks = connection
        state.claudeFound = claudeCode.found
        (state.sessions, state.summary) = island.sessions
        state.handsFree = voice.handsFree
        state.mic = mic.state
        state.track = ambient.track
        state.focus = ambient.focusPhase
        state.brains = brains
        state.islandVisible = !settings.value.hidden
        takeChatKey()
        state.refusedHotKeys = hotKeys.refused
        askBrains()   // for the next time it opens: a key may have been added since
        if claudeCode.version == nil { askClaudeCode() }
        Task { await listen() }   // nothing to do, unless his folder has been thrown away since
        return state
    }

    /// One asking at a time: of an address that nobody answers at it hears long after the next one has been put in.
    private func askBrains() {
        asking?.cancel()
        asking = Task {
            let found = await router.allCapabilities()
            if !Task.isCancelled { brains = found }
        }
    }

    func perform(_ action: MenuAction) {
        if AppShell.perform(action, settings: settings) { return }
        switch action {
        case .connectHooks: changeHooks(tr("Connected to Claude Code", "Claude Code подключён")) {
            try HooksInstaller.install(claudeVersion: ClaudeCode.installedVersion())
        }
        case .disconnectHooks: changeHooks(tr("Disconnected from Claude Code", "Claude Code отключён")) { try HooksInstaller.uninstall() }
        case .openTile(let id): island.handle(.openTile(id))
        case .toggleHandsFree: toggleHandsFree()
        case .openChat:
            settings.update { $0.hidden = false }
            island.openChat(typing: true)
            window.takeKeyboard()   // open already, it may have given it up
        case .ask(let text):
            settings.update { $0.hidden = false }
            island.openChat(typing: false)
            brain.send(text, onText: nil, onEnd: nil)
        case .music(let command): Task { await ambient.music(command) }
        case .toggleMic: toggleMic()
        case .focus(let on): ambient.focus(on)
        case .chooseLook: looks.show()
        case .dance: island.post(IslandEvent(mood: .dance))
        case .showIsland(let on): settings.update { $0.hidden = !on }
        case .reopen:
            if AppShell.reopenAfterQuit() { NSApp.terminate(nil) } else {
                island.chatNotice(tr("I can't open myself again. Quit me from the menu, then open me from Applications.",
                                     "Не могу открыть себя заново. Выйдите через меню и откройте меня из «Программ»."))
            }
        case .quit: NSApp.terminate(nil)
        case .setting, .launchAtLogin, .openKeys, .allow, .open, .reportProblem, .showLog: break   // the shell's own, done above
        }
    }

    /// The key that brings the chat puts it away again, unless the user has been typing elsewhere since.
    func toggleChat() { window.hasKeyboard ? island.handle(.closeChat) : perform(.openChat) }

    /// The one to name where there is room for one.
    private var chatKey: HotKey { hotKeys.refused.contains(settings.value.chatHotKey) ? .chatToo : settings.value.chatHotKey }

    func takeChatKey() {
        let wanted = settings.value.chatHotKey
        for other in [HotKey.chat, .chatCommand] where other != wanted { hotKeys.unregister(other) }
        hotKeys.registerIfFree(wanted) { [unowned self] in toggleChat() }
        NativeInput.chatKey = wanted
        guard chatKey != namedKey else { return }
        namedKey = chatKey
        window.hints.chat = chatKey
        Log.info("the key for the chat: \(chatKey.modifiers.contains(.control) ? "Control" : chatKey.modifiers.contains(.command) ? "Command" : "Option Shift") Space")
    }

    /// ⌘D in the chat. What it switches on ends with the chat; what ⇧⌘Space has switched on does not.
    private func switchVoice() {
        let on = !voice.handsFree
        voice.toggleHandsFree()
        listensForChat = on
        settings.update { $0.chatListens = on }
    }

    /// The chat has come to stay, and listens if that was the last choice made in it; or it goes, and he stops listening with it.
    private func chatStays(_ on: Bool) {
        if on {
            guard settings.value.chatListens, !voice.handsFree, window.hints.handsFree else { return }   // it asks for no permission
            return switchVoice()
        }
        if listensForChat, voice.handsFree { voice.toggleHandsFree() }
        listensForChat = false
    }

    private func toggleMic() { island.post(mic.toggle().event) }

    func toggleHandsFree() {
        if !voice.handsFree { settings.update { $0.hidden = false } }   // he does not listen out of sight
        voice.toggleHandsFree()
        listensForChat = false
    }

    /// Writes Claude Code's settings away from the main thread, then says how it went.
    private func changeHooks(_ done: String, _ change: @escaping @Sendable () throws -> HooksInstaller.Outcome) {
        Task {
            let failure = await offMain { () -> String? in
                do { _ = try change(); return nil } catch {
                    Log.error("hooks: settings not changed (\(Mirror(reflecting: error).children.first?.label ?? "unknown"))")
                    return "\(error)"
                }
            }
            await listen()   // what was in the way may be gone by now
            if let failure { return island.chatNotice(failure) }
            if case .silent(let why) = connection { return island.chatNotice(why) }
            island.post(IslandEvent(text: done, icon: .check))
        }
    }
}
