import AppKit
import Observation
import TishkaCore

/// The app: makes every part, connects them to one another, and starts them. What happens when is decided by
/// the island and the features; this only carries it from one to the other.
@MainActor final class Tishka: NSObject, NSApplicationDelegate {
    private let settings: SettingsStore
    private let island: Island
    private let window: IslandWindowController
    private let looks: LookWindow
    private let ambient: Ambient
    private let scanner: AgentScanner
    private let claude: ClaudeWatch
    private let keepAwake: KeepAwake
    private let mic = MicMute()
    private let router: LLMRouter
    private let brain: Brain
    private let hands: Hands
    private let voice: Voice
    private let server: EventServer
    private let hotKeys = HotKeys()
    private let chimes = Chimes()
    private var status: StatusItem?
    private var privacy: PermissionWatch?
    /// Rings when the island next has something to do by the clock.
    private var alarm: Timer?
    /// What each brain said when it was last asked: asking takes time, and a menu cannot wait.
    private var brains: [LLMCapabilities] = []

    init(settings: SettingsStore) {
        self.settings = settings
        let island = Island(stateFile: Paths.state)
        self.island = island
        let window = IslandWindowController(island: island, settings: settings)
        self.window = window
        looks = LookWindow(settings: settings)
        ambient = Ambient(island: island, settings: settings)
        scanner = AgentScanner(settings: settings) { island.post($0) }
        let claude = ClaudeWatch(settings: settings) { island.post($0) }
        self.claude = claude
        keepAwake = KeepAwake(settings: settings)
        router = LLMRouter(settings: settings, keys: KeyStore(), onDevice: OnDeviceModel.client())
        brain = Brain(llm: router, island: island)
        hands = Hands(island: island, llm: router, willAct: window.releaseKeyboard)
        voice = Voice(island: island, settings: settings, chat: brain, llm: router)
        server = EventServer { events in
            // A queue rather than a task for each: what happened first is shown first.
            DispatchQueue.main.async { MainActor.assumeIsolated { events.forEach { island.post(claude.heard($0)) } } }
        }
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let isNew = !FileManager.default.fileExists(atPath: Paths.home.path)   // the log makes the folder
        Log.open()
        Log.info("\(AppInfo.name) \(AppInfo.version) on macOS \(ProcessInfo.processInfo.operatingSystemVersionString)")
        connectIsland()
        brain.ambientMood = { [ambient] in ambient.mood }
        brain.hands = hands
        hands.musicControl = { [ambient] in
            guard let command = MusicCommand(rawValue: $0) else { return nil }
            return await ambient.music(command)?.name
        }
        status = StatusItem(state: { [unowned self] in menu() }, perform: { [unowned self] in perform($0) })
        hotKeys.register(.handsFree) { [unowned self] in toggleHandsFree() }
        hotKeys.register(.micMute) { [unowned self] in toggleMic() }
        mic.onChange = { [unowned self] in island.post(mic.state.event) }
        privacy = Permissions.watch { [unowned self] in permissionsChanged() }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [island] _ in
            MainActor.assumeIsolated { _ = island.tick() }   // timers do not count the time asleep
        }

        settings.observe { [unowned self] in follow($1, after: $0) }
        follow(settings.value, after: nil)
        permissionsChanged()
        Task.detached { [server] in
            do { try server.start() } catch { Log.error("hooks: not listening: \(error)") }
        }
        ambient.start()
        scanner.start()
        claude.start()
        voice.start()
        askBrains()
        followWork()
        if isNew { island.post(IslandEvent(mood: .dance, text: tr("Hi! I live up here", "Привет! Я живу здесь"))) }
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
        effects.talk = { [voice] in voice.talk() }
        effects.cancelVoice = { [voice] in voice.cancel() }
        effects.stopHandsFree = { [voice] in if voice.handsFree { voice.toggleHandsFree() } }
        effects.toggleMusic = { [ambient] in Task { await ambient.music(ambient.track?.playing == true ? .pause : .play) } }
        effects.chime = { [chimes] in chimes.play($0) }
        effects.holdConfirmKeys = { [hotKeys, island, window, settings] on in
            hotKeys.holdConfirmKeys(on) { island.handle(.answer($0)) }
            if settings.value.hidden { on ? window.show() : window.hide() }   // his hands ask where it can be seen, or not at all
        }
        // Not from inside the island's own pass: a menu runs the main loop until it closes.
        effects.showMenu = { [unowned self] in DispatchQueue.main.async { self.status?.popUp() } }
        effects.schedule = { [unowned self] in wake(at: $0) }
        island.effects = effects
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
        if let old, (old.provider, old.localURL, old.localFast) != (new.provider, new.localURL, new.localFast) { askBrains() }
        if let old, new.meetings, !old.meetings { Task { await Permissions.allow(.calendar) } }
    }

    private func permissionsChanged() {
        let talks = Permissions.status(.microphone) == .granted && Permissions.status(.speech) == .granted
        window.hints = IslandHints(handsFree: talks, dictation: talks && Permissions.status(.accessibility) == .granted)
        ambient.refreshMeetings()
    }

    /// Whether Claude Code's settings carry his hooks. One small file, read when it matters: the command line changes it too.
    private var connection: MenuState.Hooks {
        switch HooksInstaller.status().state {
        case .installed: .connected
        case .outdated: .outdated
        case .notInstalled, .noFile: .notConnected
        case .unreadable: .unreadable
        }
    }

    // MARK: The menu

    private func menu() -> MenuState {
        var state = MenuState(reading: settings.value)
        state.hooks = connection
        state.handsFree = voice.handsFree
        state.mic = switch mic.state { case .on: .live; case .muted: .muted; case .unavailable: .cannotMute }
        state.track = ambient.track.map { MenuState.Track(name: $0.name, artist: $0.artist, playing: $0.playing) }
        state.focusEndsAt = ambient.focusEndsAt
        state.brains = brains
        state.brain = brains.first { $0.problem == nil }?.provider
        state.islandVisible = !settings.value.hidden
        state.refusedHotKeys = hotKeys.refused
        askBrains()   // for the next time it opens: a key may have been added since
        return state
    }

    private func askBrains() { Task { brains = await router.allCapabilities() } }

    private func perform(_ action: MenuAction) {
        if AppShell.perform(action, settings: settings) { return }
        switch action {
        case .connectHooks: changeHooks(tr("Connected. New sessions will show up here", "Готово. Новые сессии появятся здесь")) {
            try HooksInstaller.install(claudeVersion: ClaudeCode.installedVersion())
        }
        case .disconnectHooks: changeHooks(tr("Disconnected from Claude Code", "Claude Code отключён")) { try HooksInstaller.uninstall() }
        case .toggleHandsFree: toggleHandsFree()
        case .openChat:
            settings.update { $0.hidden = false }
            island.openChat(typing: true)
            window.takeKeyboard()   // open already, it may have given it up
        case .ask(let text):
            settings.update { $0.hidden = false }
            island.openChat(typing: false)
            brain.send(text, onText: nil, onEnd: nil)
        case .music(let command):
            let command: MusicCommand = switch command { case .playPause: .playPause; case .next: .next; case .previous: .previous }
            Task { await ambient.music(command) }
        case .toggleMic: toggleMic()
        case .focus(let on): ambient.focus(on)
        case .chooseLook: looks.show()
        case .dance: island.post(IslandEvent(mood: .dance))
        case .showIsland(let on): settings.update { $0.hidden = !on }
        case .reopen: if AppShell.reopenAfterQuit() { NSApp.terminate(nil) }
        case .quit: NSApp.terminate(nil)
        case .setting, .launchAtLogin, .openKeys, .allow, .open, .reportProblem, .showLog: break   // the shell's own, done above
        }
    }

    private func toggleMic() { island.post(mic.toggle().event) }

    private func toggleHandsFree() {
        if !voice.handsFree { settings.update { $0.hidden = false } }   // he does not listen out of sight
        voice.toggleHandsFree()
    }

    /// Writes Claude Code's settings away from the main thread, then says how it went.
    private func changeHooks(_ done: String, _ change: @escaping @Sendable () throws -> HooksInstaller.Outcome) {
        Task {
            let failure = await Task.detached { () -> String? in
                do { _ = try change(); return nil } catch { return "\(error)" }
            }.value
            if let failure { Log.error("hooks: \(failure)") }
            island.post(IslandEvent(text: failure ?? done, icon: failure == nil ? .check : .exclamation))
        }
    }
}

extension Island {
    /// A session over SSH or in the background has no window on this Mac, and an app may have quit since. He says so
    /// then: a click that nothing answers looks broken.
    func answerClick(found: Bool) {
        guard !found else { return }
        post(IslandEvent(text: tr("Can't find its window", "Окно не найдено"), icon: .search))
    }
}
