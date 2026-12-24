import Foundation

/// An instant command that is known to name something real.
enum InstantPlan: Equatable {
    /// nil: the app is installed but not open.
    case quit(HandsApp?, said: String)
    case open(String)
    case scroll(ScrollDirection, amount: Int)
    case key(KeyCombo)
}

// Commands carried out at once, with no model: the hands' own ("open Safari", "next tab") and the Mac's ("lock the screen").
extension HandsEngine {
    /// nil: it reads like a command but names nothing he can find ("open a new tab", "quit the
    /// browser"). That is for a model to work out, not for an error.
    func resolve(_ command: InstantCommand) async -> InstantPlan? {
        switch command {
        case .quit(let said):
            if let app = running(said) { return .quit(app, said: app.name) }
            return await desktop.locateApp(said) != nil ? .quit(nil, said: said) : nil
        case .open(let said):
            if case .app(let name) = await offMain({ [home] in OpenRules.target(said, home: home) }), await desktop.locateApp(name) == nil { return nil }
            return .open(said)
        case .scroll(let direction, let amount):
            return .scroll(direction, amount: amount)
        case .key(let written):
            guard let combo = try? KeyCombo.parse(written), combo.key != nil else { return nil }
            return .key(combo)
        }
    }

    func instantly(_ plan: InstantPlan, _ run: HandsRun) async throws -> HandsOutcome {
        let action: HandsAction, input: HandsInput
        switch plan {
        case .quit(let app, let said):
            // Quitting and opening need no permission at all, and never show the drop.
            guard let app else { return ended(run, .done, tr("\(said) isn't open.", "Приложение \(said) не запущено.")) }
            guard try await gate(.quitApp(app.name), run) else { return ended(run, .stopped, tr("I left \(app.name) open.", "Не стал закрывать \(app.name).")) }
            guard desktop.quit(app) else {
                throw HandsError(tr("\(app.name) didn't take my request to quit.", "\(app.name) не ответил на просьбу закрыться."))
            }
            run.acted.append(HandsDoing.phrase(.quitApp(app.name)))
            return ended(run, .done, tr("Quit \(app.name).", "Закрыл \(app.name)."))
        case .open(let said):
            // The same gate as the model's `open`: a program, an alias or an odd place asks first.
            guard try await gate(.open(said), run), let place = run.opening else {
                return ended(run, .stopped, tr("I didn't open \(said).", "Я не стал открывать \(said)."))
            }
            run.app = try await desktop.open(place)
            run.acted.append(HandsDoing.phrase(.open(said)))
            return ended(run, .done, tr("Opened \(said).", "Открыл \(said)."))
        case .scroll(let direction, let amount):
            action = .scroll(at: nil, direction: direction, amount: amount, modifiers: [])
            input = .scroll(at: desktop.pointer, direction: direction, amount: amount, modifiers: [])
        case .key(let combo):
            action = .key(combo, repeats: 1)
            input = .key(combo, repeats: 1)
        }
        // A scroll or a key needs Accessibility only.
        try await setup(run, needScreen: false)
        await prepare(run)
        do {
            guard try await gate(action, run) else { return ended(run, .stopped, tr("OK, I left it.", "Хорошо, не трогаю.")) }
            try await desktop.perform(input)
        } catch let error as HandsError {
            if error.refused { return ended(run, .stopped, error.message) }
            throw HandsError(tr("That didn't work.", "Не получилось."))   // the reason itself is worded for a model
        }
        run.acted.append(HandsDoing.phrase(action))
        return ended(run, .done, tr("Done.", "Готово."))
    }

    // MARK: - Mac commands

    /// Never throws: whatever goes wrong becomes the reply.
    /// - Parameter own: the user said it himself, and reads the reply himself.
    func runMac(_ command: MacCommand, own: Bool) async -> (reply: HandsReply, ok: Bool) {
        var quotes = false
        do {
            let text = try await carryOut(command, own, &quotes)
            return (HandsReply(text, quotesScreen: quotes), true)
        } catch let error as HandsError {
            return (HandsReply(error.message), false)
        } catch {
            Log.error("hands: a Mac command failed (\(type(of: error)))")
            return (HandsReply(tr("That didn't work. macOS may need to allow \(AppInfo.name) first.", "Не получилось. Возможно, macOS сначала должна разрешить это \(AppInfo.name).")), false)
        }
    }

    private func carryOut(_ command: MacCommand, _ own: Bool, _ quotes: inout Bool) async throws -> String {
        switch command {
        case .lock:
            guard desktop.permissions().accessibility else {
                throw HandsError(tr("I need Accessibility permission to lock the screen (System Settings → Privacy & Security → Accessibility).",
                                    "Чтобы заблокировать экран, мне нужно разрешение «Универсальный доступ» (Системные настройки → Конфиденциальность и безопасность → Универсальный доступ)."))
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
        case .music(let what):
            guard let musicControl else { return tr("I can't control music yet.", "Я пока не умею управлять музыкой.") }
            guard let track = await musicControl(what.rawValue)?.oneLine.clipped(80), !track.isEmpty else {
                return tr("Nothing is playing in Spotify or Music.", "В Spotify и «Музыке» сейчас ничего не играет.")
            }
            switch what {
            case .play: return tr("Playing \(track).", "Играет \(track).")
            case .pause: return tr("Paused \(track).", "На паузе: \(track).")
            case .next, .previous: return tr("Now: \(track).", "Сейчас: \(track).")
            }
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
        guard run == nil, !questions.isPending else { throw HandsError(busy) }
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
