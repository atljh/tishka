import Foundation

/// A command, and what it comes to on this Mac. nil: that has to be looked for on the screen when its turn comes.
typealias InstantStep = (command: InstantCommand, action: HandsAction?)

// Commands carried out at once, with no model: the hands' own ("open Safari", "press Save") and the Mac's ("lock the screen").
extension HandsEngine {
    /// Opens the app that a sentence begins with while the rest of it is still being said. Only where it is called just that
    /// and takes no yes, and only what may be opened twice: once it is over, all of the sentence is carried out. A page would
    /// get a second tab, and Mission Control goes away again.
    public func ahead(_ text: String) async {
        guard obstacle == nil, case .open(let said, _)? = InstantCommand.opening(text)?.first, case .path(let path)? = try? await locate(said),
              AppMatch.isCalled(said, path), !["/Mission Control.app", "/Launchpad.app", "/Apps.app"].contains(where: path.hasSuffix) else { return }
        // Where no model has hands, the end of the sentence opens it only if all of it are commands.
        if InstantCommand.steps(text) == nil, !(await hands().hasHands) { return }
        let opener = await desktop.opener(of: path)
        guard await offMain({ [home] in OpenRules.check(path: path, home: home, opener: opener) }) == .allow, obstacle == nil else { return }
        _ = try? await desktop.open(.path(path))
    }

    /// nil: one of them reads like a command but names nothing he can find ("open Xyzzy", "quit the browser"). That is for a
    /// model to work out, not for an error.
    /// - Parameter byName: only an app that is called just that: "open message 5 and reply" is not Messages.
    func resolve(_ commands: [InstantCommand], byName: Bool = false) async -> [InstantStep]? {
        var steps: [InstantStep] = []
        for command in commands {
            let action = await resolve(command, byName)
            guard action != nil || command.looks || command.byMac != nil else { return nil }
            steps.append((command, action))
        }
        return steps
    }

    private func resolve(_ command: InstantCommand, _ byName: Bool) async -> HandsAction? {
        switch command {
        case .quit(let said):
            if let app = running(said) { return .quitApp(app.name) }
            // An app that is installed and not open is answered at once, if that is what they said: "note" is no app.
            guard let path = await desktop.locateApp(said), AppMatch.isCalled(said, path) else { return nil }
            return .quitApp(said)
        case .open(let said, let whole):
            if case .app(let name) = await offMain({ [home] in OpenRules.target(said, home: home) }) {
                guard let there = await place(of: name) else { return nil }
                if whole || byName, case .path(let path) = there, !AppMatch.isCalled(name, path) { return nil }
            }
            return .open(said)
        case .scroll(let direction, let amount): return .scroll(at: nil, direction: direction, amount: amount, modifiers: [])
        case .key(let combo): return .key(combo, repeats: 1)
        case .type(let text, nil):
            // "Type hello in Notes" names a place he would have to go to first.
            if let place = Self.lastPlace.group(1, in: text), await desktop.locateApp(place) != nil { return nil }
            return .type(text)
        case .press, .window, .type, .seek, .inBrowser, .inField, .mac: return nil
        }
    }
    private static let lastPlace = HandsPattern(#"\s(?:in|into|в|во)\s+(?:the\s+|приложени[ие]\s+)?(\S+(?:\s\S+){0,2})$"#)

    /// The steps of one sentence, each as soon as the last one shows.
    /// - Parameter goesOn: a model takes over behind the last of them.
    func instantly(_ steps: [InstantStep], _ run: HandsRun, goesOn: Bool = false) async throws -> HandsOutcome {
        // What they said is meant for the app they are in, and the first time they go to System Settings to allow it.
        let there = desktop.frontApp()
        if steps.contains(where: { $0.command.places || $0.command.byMac == nil && $0.action?.isForNoApp != true }) { try await setup(run, needScreen: false) }
        run.acts = desktop.user.acts
        // A long text takes a while, and so do several steps: Esc twice stops him, and so does whatever the user does themselves.
        let types = if case .type = steps[0].command { true } else { false }
        if types || goesOn || steps.count > 1 { watch(run) }
        var last: HandsAction?, sentence = "", quiet: String?, before: Int?   // the window in front before a new one comes up
        for (index, step) in steps.enumerated() {
            var known = step.action
            if index > 0, step.command == steps[index - 1].command, case .key? = last { known = last }   // "press Delete five times": it was a key the first time
            let opened = if case .open? = last { true } else { false }
            if let old = before {
                // An event in the calendar is no new window, and the old one stays where it is.
                var isNew = false
                try await until(HandsLimits.coming) { isNew = await self.mac.frontWindow() != old; return isNew }
                before = nil
                if !isNew {
                    try alone(run)
                    run.lost = true
                    throw HandsError(tr("No new window came up.", "Новое окно не появилось."))
                }
            } else if let last {
                // Which window is in front is like where the keyboard is.
                try await settle(after: last, before: known ?? (step.command.places ? .type("") : .pressElement(0)), run)
            }
            try alone(run)
            if step.command.places, last == nil {   // the one they were in, and not System Settings
                run.app = there
                try await prepare(run)
            }
            if let command = step.command.byMac {
                var quotes = false
                do {
                    sentence = try await carryOut(command, run.own, &quotes, in: opened ? run.app : nil, within: opened ? HandsLimits.opening : HandsLimits.coming)
                } catch let error where !(error is CancellationError) {
                    try alone(run)
                    if case .music = command { run.lost = true }   // nothing plays yet, and a model finds the button
                    // It is quiet already, as far as he can tell: "pause the music and open Zoom".
                    guard command == .music(.pause), index < steps.count - 1, !goesOn, !(await hands().hasHands) else { throw refusal(error) }
                    (run.lost, quiet) = (false, refusal(error).message)
                    continue
                }
                if case .place(let place) = command {
                    run.acted.append(tr("Moving the window", "Двигаю окно"))
                    run.history.did(step: 0, "moved the window in front: \(place)", risk: nil)
                } else {
                    run.acted.append(sentence.trimmingCharacters(in: ["."]))
                    run.history.did(step: 0, sentence, risk: nil)
                }
                continue
            }
            run.goesNoFurther = !goesOn && index == steps.count - 1
            let action: HandsAction
            if let known, known.isForNoApp {
                run.app = nil
                action = known
            } else {
                if !opened { run.app = last == nil ? there : nil }   // after a press it is whichever is in front by now
                try await prepare(run)
                if let known { action = known } else { action = try await find(step.command, run, opened: opened, waits: index > 0) }
                if opened, case .type = action { try await field(run) }
            }
            if index + 1 < steps.count, steps[index + 1].command.places, step.command.bringsWindow, action.usesKeyboard { before = await mac.frontWindow() }
            // For the model that may have to go on from here.
            let what = action.text.map { "type \($0.clipped(300).jsonQuoted)" } ?? phrase(action, run)
            let did = try await perform(HandsCall(tool: "a quick command", action: action, say: "", label: what), run)
            run.history.did(step: 0, did.line, risk: HandsStepText.riskLine(tool: "a quick command", action: action, failed: did.failed))
            if did.declined { return ended(run, .stopped, declined(action)) }
            if let error = did.error {
                try alone(run)
                switch action {
                case .open: throw error   // these are worded for the user, and most of the others for a model
                case .quitApp(let app): throw HandsError(tr("\(app) didn't take my request to quit.", "\(app) не ответил на просьбу закрыться."))
                default:
                    if error.refused, run.acted.isEmpty { return ended(run, .stopped, error.message) }
                    run.lost = !error.refused && (step.command.looks || !run.own)
                    throw error.refused ? error : HandsError(tr("That didn't work.", "Не получилось."))
                }
            }
            last = did.changed ? did.action : nil
            sentence = done(action, did, run)
        }
        return ended(run, .done, steps.count == 1 ? sentence : quiet ?? tr("Done.", "Готово."))
    }

    /// Waits for something to write in where he has just opened an app or a page. The address above a page is not meant.
    private func field(_ run: HandsRun) async throws {
        let page = if case .url? = run.opening { true } else { false }
        func isThere() async -> Bool { await desktop.inspect(at: nil).map { $0.isText && !(page && RiskRules.isAddress($0)) } == true }
        try await until(HandsLimits.opening) { await isThere() }
        guard page, !(await isThere()) else { return }   // what an app gets that says nothing is for the gate to judge
        run.lost = true
        throw HandsError(tr("Nothing on that page is ready to be written in.", "На этой странице некуда печатать."))
    }

    /// Throws when the task is over, or when the user has begun to do something themselves.
    private func alone(_ run: HandsRun) throws {
        try checkpoint(run)
        guard desktop.user.acts != max(run.acts, run.agreed) else { return }
        run.lost = !run.own   // a task waits until they are finished, and goes on with the model
        throw HandsError(tr("You took over, so I stopped.", "Вы взялись сами, поэтому я остановился."))
    }

    private func declined(_ action: HandsAction) -> String {
        switch action {
        case .open(let said): tr("I didn't open \(said).", "Я не стал открывать \(said).")
        case .quitApp(let said): tr("I left \(said) open.", "Не стал закрывать \(said).")
        default: tr("OK, I left it.", "Хорошо, не трогаю.")
        }
    }

    private func done(_ action: HandsAction, _ did: Did, _ run: HandsRun) -> String {
        switch action {
        case .open(let said):
            if let words = InstantCommand.sought(said) { return tr("Searched for \(words.named).", "Ищу \(words.named).") }
            return tr("Opened \(said).", "Открыл \(said).")
        case .quitApp(let said) where !did.changed: return tr("\(said) isn't open.", "Приложение \(said) не запущено.")
        case .quitApp(let said): return tr("Quit \(run.quitting?.name ?? said).", "Закрыл \(run.quitting?.name ?? said).")
        case .pressElement:
            guard let name = element(of: action, run)?.caption?.oneLine.clipped(60).named else { break }
            return tr("Pressed \(name).", "Нажал \(name).")
        default: break
        }
        return tr("Done.", "Готово.")
    }

    // MARK: - Finding what was named

    /// What a command lands on that names something on the screen.
    /// - Parameters:
    ///   - opened: he has just opened the app he works in. Otherwise it is whichever is in front.
    ///   - waits: what he did before may still have to bring it up.
    private func find(_ command: InstantCommand, _ run: HandsRun, opened: Bool, waits: Bool) async throws -> HandsAction {
        switch command {
        case .inBrowser(let combo):
            if let app = run.app, await desktop.isBrowser(app) || !["r", "["].contains(combo.key) && RiskRules.isTerminal(app) { return .key(combo, repeats: 1) }
            run.lost = true
            throw HandsError(tr("That is for a browser, and none is in front.", "Это для браузера, а впереди не браузер."))
        case .seek(let text):
            // Without one the words would go into the document.
            var field = false
            try await until(HandsLimits.coming) {
                field = await self.desktop.inspect(at: nil).map { $0.isText && $0.role != "AXTextArea" } == true
                return field
            }
            if field { return .type(text) }
            run.lost = true
            throw HandsError(tr("No field to search in came up.", "Поле для поиска не открылось."))
        case .inField(let combo):
            if let focus = await desktop.inspect(at: nil), focus.isText, focus.role != "AXTextArea" || RiskRules.isSearch(focus.name) { return .key(combo, repeats: 1) }
            run.lost = true
            throw HandsError(tr("The cursor isn't in a field.", "Курсор стоит не в поле ввода."))
        default: break
        }
        let begun = clock.now, (what, name): (HandsLook, SpokenName?) = switch command {
        case .window(let button): (.button(button), nil)
        case .press(let said), .type(_, .some(let said)): (.called(SpokenName(said)), SpokenName(said))
        default: (.windows, nil)
        }
        let limit = opened ? HandsLimits.opening : HandsLimits.coming, page = if opened, case .url? = run.opening { true } else { false }
        var waits = waits && name?.isRelative != true, why = tr("No app is open.", "Ни одно приложение не открыто.")
        for _ in 0...Int(limit / HandsLimits.comingPoll) {
            if !opened { run.app = desktop.frontApp() }
            guard let app = run.app else { break }
            if NeverRead.matches(app) { throw HandsError(RiskRules.passwordManager, refused: true) }
            run.list = await desktop.elements(of: app, what)
            try alone(run)
            waits = waits || run.list.woken
            let passed = clock.now.timeIntervalSince(begun), (one, several) = pick(command, name)
            // A browser has a menu called History, and the page that is meant may only begin to say what is on it.
            let early = waits && passed < (page || run.list.woken ? limit : HandsLimits.windowsFirst)
            if let one, !early || !run.list.windows[one.window].menuBar {
                if case .type(let text, _) = command { return .typeInto(element: one.id, text: text) }
                return .pressElement(one.id)
            }
            let it = name?.said.clipped(60).named
            why = run.list.silent ? tr("\(app.name) isn't answering.", "\(app.name) не отвечает.")
                : several ? tr("There are several called \(it ?? "") here, and I can't tell which one you mean.", "Здесь несколько \(it ?? ""), и я не знаю, какой из них вам нужен.")
                : it.map { tr("I can't find \($0) in \(app.name).", "Не нашёл \($0) в \(app.name).") } ?? tr("\(app.name) has no window to do that with.", "У \(app.name) нет окна, с которым это сделать.")
            // "Delete" is a key as well, if nothing on the screen is called that.
            if !waits || passed >= limit, !several, case .press = command, let combo = name?.combo { return .key(combo, repeats: 1) }
            guard waits, passed < limit else { break }
            try await pause(HandsLimits.comingPoll)
        }
        run.lost = true
        throw HandsError(why)
    }

    /// The one thing on the list that is meant: something to press before a mere label, what is called just that before what
    /// only sounds like it, and what is further in front. Where two are alike in all of this nobody can tell. A key comes
    /// before what a menu calls by its name: "press Delete" in a text.
    private func pick(_ command: InstantCommand, _ name: SpokenName?) -> (one: HandsElement?, several: Bool) {
        guard let list = run?.list.elements else { return (nil, false) }
        let writes = if case .type = command { true } else { false }
        var those: [HandsElement] = [], best = Int.max
        for element in list where !writes || element.isField {
            var rank = element.window + (element.role == "AXStaticText" ? 1000 : 0)
            if let name {
                guard let distance = name.distance(to: element.caption, field: element.isField) else { continue }
                rank += distance * 10
            }
            if rank < best { (best, those) = (rank, []) }
            if rank == best { those.append(element) }
        }
        return (those.count == 1 ? those[0] : nil, those.count > 1)
    }

    // MARK: - Mac commands

    /// Never throws: whatever goes wrong becomes the reply.
    /// - Parameter own: the user said it himself, and reads the reply himself.
    func runMac(_ command: MacCommand, own: Bool) async -> (reply: HandsReply, ok: Bool) {
        var quotes = false, state = HandsOutcome.State.failed
        let begun = clock.now
        defer { Log.info("hands: command \(state.rawValue) in \(milliseconds(since: begun)) ms, 0 steps") }
        do {
            let text = try await carryOut(command, own, &quotes)
            state = .done
            return (HandsReply(text, quotesScreen: quotes), true)
        } catch {
            return (HandsReply(refusal(error).message), false)
        }
    }

    private func refusal(_ error: any Error) -> HandsError {
        if let error = error as? HandsError { return error }
        Log.error("hands: a Mac command failed (\(type(of: error)))")
        return HandsError(tr("That didn't work. macOS may need to allow \(AppInfo.name) first.", "Не получилось. Возможно, macOS сначала должна разрешить это \(AppInfo.name)."))
    }

    /// - Parameters:
    ///   - app: he has just opened it, and what is told to move or to play is that one, as soon as it is there.
    ///   - limit: how long it may take.
    private func carryOut(_ command: MacCommand, _ own: Bool, _ quotes: inout Bool, in app: HandsApp? = nil,
                          within limit: TimeInterval = HandsLimits.windowsFirst) async throws -> String {
        switch command {
        case .lock:
            guard desktop.permissions().accessibility else {
                throw HandsError(tr("I can't lock the screen yet.", "Пока не могу заблокировать экран.") + " " + Permission.accessibility.allowIt)
            }
            // Whatever he was doing ends first: nothing may go on typing at a locked screen.
            stop(away: true)
            _ = await run?.job?.value
            guard await desktop.freeKeyboard() else { throw keyboardKept }
            try await mac.lockScreen()
            return tr("Locked.", "Заблокировал.")
        case .screenText:
            guard desktop.permissions().screen else { throw cannotSee() }
            let lines = try await mac.screenText()
            guard !lines.isEmpty else { return tr("I couldn't find any text on your screen.", "Я не нашёл текста на экране.") }
            mac.copy(lines.joined(separator: "\n"))
            return tr("Copied \(lines.count) \(lines.count == 1 ? "line" : "lines") from your screen.",
                      "Скопировал с экрана \(lines.count) \(L10n.plural(lines.count, "строку", "строки", "строк")).")
        case .screenCode:
            guard desktop.permissions().screen else { throw cannotSee() }
            let codes = try await mac.screenCodes()
            guard let first = codes.first else { return tr("I don't see a QR code on your screen.", "Я не вижу QR-кода на экране.") }
            mac.copy(first)
            let copied = codes.count == 1 ? tr("Copied the code", "Скопировал код") : tr("Copied the first of \(codes.count) codes", "Скопировал первый из \(codes.count) кодов")
            guard own else { return copied + "." }   // a model asked, and what a code says stays on this Mac
            quotes = true
            return "\(copied): \(first.oneLine.visible.clipped(200))"
        case .sleepDisplay:
            try await mac.sleepDisplay()
            return tr("Display off.", "Экран выключен.")
        case .emptyTrash:
            return try await confirmed(tr("Empty the trash? This can’t be undone.", "Очистить корзину? Это нельзя отменить."),
                                       no: tr("Left the trash alone.", "Корзину не трогаю.")) {
                try await self.mac.emptyTrash()
                return tr("Trash emptied.", "Корзина очищена.")
            }
        case .eject:
            let count = try await mac.ejectAll()
            return count == 0 ? tr("Nothing to eject.", "Извлекать нечего.")
                : tr("Ejected \(count) \(count == 1 ? "disk" : "disks").", "Извлёк \(count) \(L10n.plural(count, "диск", "диска", "дисков")).")
        case .dark:
            try await mac.setDarkMode(true)
            return tr("Dark mode.", "Тёмная тема.")
        case .light:
            try await mac.setDarkMode(false)
            return tr("Light mode.", "Светлая тема.")
        case .toggleDark:
            try await mac.setDarkMode(nil)
            return tr("Switched.", "Переключил.")
        case .hideIcons:
            try await mac.setDesktopIcons(shown: false)
            return tr("Desktop icons hidden. Say “show desktop icons” to bring them back.",
                      "Значки на рабочем столе скрыты. Скажите «покажи значки», чтобы вернуть их.")
        case .showIcons:
            try await mac.setDesktopIcons(shown: true)
            return tr("Desktop icons are back.", "Значки снова на рабочем столе.")
        case .desktop:
            try await mac.showDesktop()
            return tr("Done.", "Готово.")   // or the windows are back
        case .place(let place):
            guard desktop.permissions().accessibility else {
                throw HandsError(tr("I can't move windows yet.", "Пока не могу двигать окна.") + " " + Permission.accessibility.allowIt)
            }
            var moved = false
            let acts = desktop.user.acts
            try await until(limit) {
                if self.desktop.user.acts != acts { return true }   // they have a window of their own in hand
                if let app, self.desktop.frontApp()?.isSame(as: app) != true { return false }
                moved = await self.mac.placeWindow(place)
                return moved
            }
            guard moved else { throw HandsError(tr("There is no window here that I can move.", "Здесь нет окна, которое я могу передвинуть.")) }
            return tr("There it is.", "Готово.")
        case .music(let what):
            guard let musicControl else { throw HandsError(tr("I can't control music yet.", "Я пока не умею управлять музыкой.")) }
            // A player that has just been opened is the one they mean, and does not know at once what it played last.
            let player = MusicPlayer.allCases.first { $0.bundleID == app?.bundleID }, acts = desktop.user.acts
            var heard: String?
            try await until(player == nil ? 0 : limit) {
                if self.desktop.user.acts != acts { return true }
                heard = await musicControl(what.rawValue, player)
                return heard != nil   // once it has been told, a song without a name is one too
            }
            guard let track = heard?.oneLine.clipped(80) else { throw HandsError(tr("Nothing is playing in Spotify or Music.", "В Spotify и «Музыке» сейчас ничего не играет.")) }
            if track.isEmpty { return tr("Done.", "Готово.") }
            switch what {
            case .play: return tr("Playing \(track).", "Играет \(track).")
            case .pause: return tr("Paused \(track).", "На паузе: \(track).")
            case .next, .previous: return tr("Now: \(track).", "Сейчас: \(track).")
            }
        case .sound(let sound):
            guard let level = try await mac.setSound(sound) else {
                throw HandsError(tr("What plays the sound here has no volume that I can set.", "У того, что здесь играет звук, нет громкости, которую я мог бы менять."))
            }
            return sound == .off ? tr("Sound off.", "Звук выключен.") : tr("Volume \(level)%.", "Громкость \(level)%.")
        case .port(let port):
            let listeners = try await mac.listeners(on: port)
            guard !listeners.isEmpty else { return nobody(on: port) }
            return listeners.map { tr("\(name($0)) (pid \($0.pid)) is on port \(port)", "\(name($0)) (pid \($0.pid)) слушает порт \(port)") }
                .joined(separator: "; ") + "."
        case .stopPort(let port):
            let listeners = try await mac.listeners(on: port)
            guard let first = listeners.first else { return nobody(on: port) }
            // Only the user's own processes, and never this app.
            let mine = listeners.filter { $0.user == mac.userName && $0.pid != mac.ownPID }
            guard !mine.isEmpty else {
                return tr("\(name(first)) on port \(port) isn't yours to stop.", "\(name(first)) на порту \(port) не ваш процесс, остановить его я не могу.")
            }
            var names: [String] = []
            for one in mine.map(name) where !names.contains(one) { names.append(one) }
            let who = names.joined(separator: ", ")
            return try await confirmed(tr("Stop \(who) on port \(port)?", "Остановить \(who) на порту \(port)?"),
                                       no: tr("Left it running.", "Оставил как есть.")) {
                // The answer can take two minutes: only what was asked about, and is still there, is stopped.
                let still = try await self.mac.listeners(on: port)
                for one in mine where still.contains(one) { self.mac.terminate(one.pid) }
                try await self.pause(self.pauses.afterStop)
                return try await self.mac.listeners(on: port).isEmpty
                    ? tr("Stopped \(who). Port \(port) is free.", "Остановил \(who). Порт \(port) свободен.")
                    : tr("I asked \(who) to stop, but port \(port) is still taken.", "Я попросил \(who) остановиться, но порт \(port) всё ещё занят.")
            }
        }
    }

    /// Asks, and does `yes` only after an Allow. How it went is the reply, and nothing else.
    private func confirmed(_ question: String, no: String, yes: () async throws -> String) async throws -> String {
        if let obstacle { throw HandsError(obstacle) }
        return try await ask(question, nil) ? try await yes() : no
    }

    /// A process name comes from outside: one line, and not too long.
    private func name(_ listener: PortListener) -> String {
        let name = listener.name.oneLine.clipped(40)
        return name.isEmpty ? "pid \(listener.pid)" : name
    }

    private func nobody(on port: Int) -> String {
        tr("Nothing is listening on port \(port).", "Порт \(port) никто не слушает.")
    }
}
