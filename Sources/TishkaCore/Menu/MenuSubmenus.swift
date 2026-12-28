import Foundation

/// The submenus: what is set once and then left alone.
extension MenuBuilder {
    var dictationMenu: MenuItem {
        let on = settings.dictation, rightOption = settings.dictationKey == "rightOption"
        let hint = !on ? tr("Off", "Выключена")
            : rightOption ? tr("Hold right Option anywhere, or press it twice", "Удерживайте правый Option где угодно или нажмите дважды")
            : tr("Hold fn anywhere, or press it twice", "Удерживайте fn где угодно или нажмите дважды")
        return MenuItem(tr("Dictation", "Диктовка"), sublabel: hint, children: [
            tick(tr("Dictate with a key", "Диктовать по клавише"), .dictation),
            radio("fn", .dictationKey("fn"), checked: !rightOption, enabled: on),
            radio(tr("Right Option", "Правый Option"), .dictationKey("rightOption"), checked: rightOption,
                  sublabel: tr("For a Mac where fn switches the keyboard language", "Если fn на этом Mac переключает раскладку"), enabled: on),
            .separator,
            tick(tr("Tidy up the text", "Причёсывать текст"), .dictationTidy,
                 sublabel: tr("The fast model fits it to the app. Off: pasted as heard",
                              "Быстрая модель подгоняет его под приложение. Выключено: вставляется как услышано"), enabled: on),
        ])
    }

    /// What the user speaks, each language by its own name. One at a time: the recogniser of the system reads no two at once.
    var speechMenu: MenuItem {
        var languages = [("en-US", "English"), ("ru-RU", "Русский"), ("uk-UA", "Українська"), ("de-DE", "Deutsch"), ("es-ES", "Español"),
                         ("fr-FR", "Français"), ("it-IT", "Italiano"), ("pl-PL", "Polski"), ("pt-BR", "Português"), ("tr-TR", "Türkçe"),
                         ("zh-CN", "中文"), ("ja-JP", "日本語"), ("ko-KR", "한국어")]
        let chosen = settings.voiceLanguage.isEmpty ? "system" : settings.voiceLanguage
        // Another one can be written into the settings file.
        if !languages.contains(where: { $0.0 == chosen }) {
            languages.append((chosen, chosen == "system" ? tr("As in macOS", "Как в macOS") : Self.oneLine(chosen, max: 20)))
        }
        let name = languages.first { $0.0 == chosen }?.1 ?? chosen
        return MenuItem(tr("You speak: \(name)", "Язык речи: \(name)"), sublabel: tr("For questions and dictation", "Для вопросов и диктовки"),
                        children: languages.map { radio($0.1, .voiceLanguage($0.0), checked: $0.0 == chosen) })
    }

    var showsMenu: MenuItem {
        MenuItem(tr("Tishka shows", "Тишка показывает"), children: [
            tick(tr("AI coding sessions", "Сессии ИИ-агентов"), .sessions,
                 sublabel: tr("Their tiles, questions and sounds", "Их плитки, вопросы и звуки")),
            tick(tr("Agents without hooks", "Агенты без хуков"), .agentScan,
                 sublabel: tr("Codex, Cursor, OpenCode, Copilot, Gemini, Antigravity: noticed by their processes",
                              "Codex, Cursor, OpenCode, Copilot, Gemini, Antigravity: он замечает их по процессам"), enabled: settings.sessions),
            tick(tr("Meetings", "Встречи"), .meetings,
                 sublabel: tr("From your calendar, shortly before they start", "Из календаря, незадолго до начала")),
            tick(tr("Camera check before calls", "Проверка камеры перед звонком"), .cameraCheck,
                 sublabel: tr("A short preview. Nothing is recorded", "Короткий предпросмотр. Ничего не записывается"),
                 enabled: settings.meetings),
            tick(tr("What's playing", "Что играет"), .music),
        ])
    }

    var nudgesMenu: MenuItem {
        MenuItem(tr("Nudges and sounds", "Напоминания и звуки"), children: [
            tick(tr("Battery, memory and disk warnings", "Предупреждения о батарее, памяти и диске"), .health),
            tick(tr("Drink water", "Попить воды"), .water),
            tick(tr("Go to bed", "Пора спать"), .bed, sublabel: tr("After midnight", "После полуночи")),
            .separator,
            tick(tr("Sound effects", "Звуковые эффекты"), .sounds),
        ])
    }

    // MARK: Brain

    var brainMenu: MenuItem {
        // Anything that is not a brain we know means "automatic", as it does to the router.
        let chosen = LLMProviderID(rawValue: settings.provider)
        /// Why a brain cannot answer, in its own words. nil while it can, and while nobody has asked it.
        func problem(_ id: LLMProviderID) -> String? {
            guard let said = state.brains.first(where: { $0.provider == id })?.problem else { return nil }
            let line = Self.oneLine(said, max: 80)
            // It cannot answer, whatever it said: a blank line would read as "ready".
            return line.isEmpty ? tr("Can't answer right now", "Сейчас не может ответить") : line
        }
        let title: String, note: String?
        if let chosen {
            title = name(chosen)
            note = problem(chosen)
        } else {
            title = tr("automatic", "автоматически")
            // The brains are asked in the background. Until one has reported, "nobody" would be a guess.
            note = state.brains.first { $0.problem == nil }.map { tr("\(name($0.provider)) answers now", "Сейчас отвечает: \(name($0.provider))") }
                ?? (state.brains.isEmpty ? nil : tr("Nobody can answer yet", "Пока ответить некому"))
        }
        let automatic = radio(tr("Automatic", "Автоматически"), .provider("auto"), checked: chosen == nil,
                              sublabel: tr("The first one that can answer", "Первый, кто может ответить"))
        let brains = [LLMProviderID.claude, .gemini, .local, .apple].map { id in
            // A brain stays choosable while it cannot answer: you pick Claude first and add its key second.
            let asked = state.brains.contains { $0.provider == id }
            return radio(name(id), .provider(id.rawValue), checked: chosen == id, sublabel: asked ? problem(id) : about(id))
        }
        return MenuItem(tr("Brain: \(title)", "Мозг: \(title)"), sublabel: note, children: [automatic] + brains + [
            .separator,
            MenuItem(tr("Add an API key…", "Добавить ключ API…"), action: .openKeys),
        ])
    }

    private func name(_ brain: LLMProviderID) -> String {
        switch brain {
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .local: return tr("Local model", "Локальная модель")
        case .apple: return tr("This Mac (Apple, on-device)", "Этот Mac (Apple, на устройстве)")
        }
    }

    /// What a brain is, for when nobody has told the menu whether it can answer. A description,
    /// not a complaint: the key may well be there.
    private func about(_ brain: LLMProviderID) -> String {
        switch brain {
        case .claude: return tr("Key: ANTHROPIC_API_KEY", "Ключ: ANTHROPIC_API_KEY")
        case .gemini: return tr("Key: GEMINI_API_KEY", "Ключ: GEMINI_API_KEY")
        case .local: return tr("Ollama or LM Studio on this Mac", "Ollama или LM Studio на этом Mac")
        case .apple: return tr("Private, text only, needs Apple Intelligence", "Приватно, только текст, нужен Apple Intelligence")
        }
    }

    // MARK: Permissions

    var permissionsMenu: MenuItem {
        // Only what the features that are switched on need: nobody should be nagged about a camera they never asked him to use.
        var wanted: [Permission] = [.microphone, .speech, .accessibility, .screen]
        if settings.meetings { wanted.append(.calendar) }
        if settings.meetings && settings.cameraCheck { wanted.append(.camera) }
        // macOS speaks about automation only for a player that is running: no answer, no row, rather than a guess.
        if settings.music, state.permissions[.automation] != nil { wanted.append(.automation) }

        let statuses = wanted.map { ($0, state.permissions[$0] ?? .notDetermined) }
        let known = statuses.filter { $0.1 != .unavailable }
        let granted = known.filter { $0.1 == .granted }.count
        var rows = statuses.map(permissionRow)
        // macOS tells a running app nothing about a new screen recording grant, and its own offer to reopen can be
        // waved away ("Later"). Then the row above would say "not allowed" for good.
        if statuses.contains(where: { $0 == (.screen, .notDetermined) || $0 == (.screen, .denied) }) {
            rows += [.separator, MenuItem(tr("Reopen Tishka", "Перезапустить Тишку"),
                                          sublabel: tr("He notices a new screen permission only at launch",
                                                       "Новое разрешение на экран он замечает только при запуске"),
                                          action: .reopen)]
        }
        return MenuItem(tr("Permissions", "Разрешения"),
                        sublabel: known.isEmpty ? nil : tr("\(granted) of \(known.count) allowed", "Разрешено \(granted) из \(known.count)"),
                        children: rows)
    }

    private func permissionRow(_ permission: Permission, _ status: PermissionStatus) -> MenuItem {
        let label = permission.name
        switch status {
        case .granted:
            return MenuItem(label, checked: true, enabled: false)
        case .unavailable:
            return MenuItem(label, sublabel: tr("Only in the packaged app", "Только в собранном приложении"), enabled: false)
        case .denied:
            // Once refused, macOS shows no prompt again: the click can only lead to the switch.
            return MenuItem(label, sublabel: tr("Switched off · click to open System Settings", "Выключено · нажмите, чтобы открыть Системные настройки"),
                            action: .allow(permission))
        case .notDetermined:
            // A running app does not see a new screen recording grant: say so before the user wonders.
            var how = permission == .screen
                ? tr("Not allowed yet · click to allow, then reopen Tishka", "Пока не разрешено · нажмите, чтобы разрешить, и перезапустите Тишку")
                : tr("Not allowed yet · click to allow", "Пока не разрешено · нажмите, чтобы разрешить")
            if permission == .accessibility, let button = state.wholeMac {
                how = tr("Not allowed yet · click, then + › Tishka › \(button)", "Пока не разрешено · нажмите, там + › Tishka › \(button)")
            }
            return MenuItem(label, sublabel: how, action: .allow(permission))
        }
    }

    // MARK: Settings

    var settingsMenu: MenuItem {
        var rows: [MenuItem] = []
        switch state.hooks {
        case .connected, .outdated, .silent:
            rows.append(MenuItem("Claude Code", sublabel: tr("Connected · click to disconnect", "Подключён · нажмите, чтобы отключить"),
                                 checked: true, action: .disconnectHooks))
        case .notConnected, .unreadable:
            break
        }
        rows += [tick(tr("Keep Mac awake while AI works", "Не давать Mac уснуть, пока работает ИИ"), .awake,
                      sublabel: state.hasBuiltInDisplay ? tr("As long as its lid is open", "Пока открыта крышка") : nil), loginRow, .separator, languageMenu]
        // "Built-in" means something only when there is a built-in display and another one to prefer it over.
        if state.displayCount > 1 && state.hasBuiltInDisplay { rows.append(displayMenu) }
        return MenuItem(tr("Settings", "Настройки"), children: rows)
    }

    /// The login item's real state: the user can remove it in System Settings.
    private var loginRow: MenuItem {
        let label = tr("Launch at login", "Запускать при входе в систему")
        switch state.loginItem {
        case .on:
            return MenuItem(label, checked: true, action: .launchAtLogin(false))
        case .off:
            return MenuItem(label, action: .launchAtLogin(true))
        case .needsApproval:
            return MenuItem(label, sublabel: tr("Waiting for your OK in System Settings › Login Items",
                                                "Ждёт разрешения в Системных настройках › Объекты входа"), action: .launchAtLogin(true))
        case .unavailable:
            return MenuItem(label, sublabel: tr("Only in the packaged app", "Только в собранном приложении"), enabled: false)
        }
    }

    private var languageMenu: MenuItem {
        let chosen = Language(rawValue: settings.language)?.rawValue ?? "system"
        func row(_ label: String, _ id: String) -> MenuItem { radio(label, .language(id), checked: chosen == id) }
        // A language is written in itself, so it can be found from the wrong one.
        return MenuItem(tr("Language", "Язык"), children: [row(tr("System", "Как в системе"), "system"), row("English", "en"), row("Русский", "ru")])
    }

    private var displayMenu: MenuItem {
        let builtIn = settings.display == "builtin"
        return MenuItem(tr("Display", "Дисплей"), children: [
            radio(tr("Main display", "Основной дисплей"), .display("primary"), checked: !builtIn,
                  sublabel: tr("The one with the menu bar", "Тот, где строка меню")),
            radio(tr("Built-in display", "Встроенный дисплей"), .display("builtin"), checked: builtIn,
                  sublabel: tr("The Mac's own screen", "Экран самого Mac")),
        ])
    }

    var helpMenu: MenuItem {
        MenuItem(tr("Help", "Справка"), children: [
            MenuItem("GitHub", action: .open(AppInfo.repoURL)),
            MenuItem(tr("Report a problem", "Сообщить о проблеме"), action: .reportProblem),
            .separator,
            MenuItem(tr("Show the log", "Показать журнал"), action: .showLog),
        ])
    }
}
