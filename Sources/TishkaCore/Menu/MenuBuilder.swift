import Foundation

/// The menu behind the menu bar icon and behind a right click on the island: what it holds for
/// this state, top to bottom. Pure: the same state always gives the same rows.
///
/// Five groups, each with a reason to be where it is: getting connected (only until it is done),
/// talking to him, what is going on right now, how he behaves, and leaving. What is set once
/// and forgotten sits in submenus, so the top level stays short.
public func buildMenu(_ state: MenuState) -> [MenuItem] { MenuBuilder(state: state).menu }

struct MenuBuilder {
    let state: MenuState
    var settings: Settings { state.settings }

    var menu: [MenuItem] {
        var rows: [MenuItem] = []
        if let connect = connectRow { rows += [connect, .separator] }

        rows += [listeningRow,
                 chatRow,
                 dictationMenu,
                 speechMenu,
                 examplesMenu,
                 .separator]

        if let sessions = sessionsMenu { rows.append(sessions) }
        if let song = songMenu { rows.append(song) }
        rows += [micRow, focusRow, .separator]

        rows += [showsMenu, nudgesMenu, brainMenu,
                 tick(tr("Read replies out loud", "Читать ответы вслух"), .speak,
                      sublabel: tr("When the question was spoken", "Когда вопрос задан голосом")),
                 permissionsMenu, settingsMenu, .separator]

        rows += [MenuItem(tr("Appearance…", "Внешний вид…"), sublabel: settings.look.form.name, action: .chooseLook),
                 MenuItem(tr("Make Tishka dance", "Пусть Тишка станцует"), action: .dance), helpMenu, .separator]

        rows += [hideRow,
                 MenuItem(tr("Quit Tishka (v\(state.version))", "Завершить Тишку (v\(state.version))"), hotKey: .quit, action: .quit)]
        return rows
    }

    // MARK: Getting connected

    /// Which sessions there are he sees anyway; with this he sees what each is doing, as it happens. So it leads the menu until it is done.
    private var connectRow: MenuItem? {
        let connect = tr("Connect Claude Code", "Подключить Claude Code")
        switch state.hooks {
        case .connected:
            return nil
        case .notConnected:
            return MenuItem(connect, sublabel: state.claudeFound
                                ? tr("To see what each session is doing, as it happens", "Чтобы сразу видеть, чем занята каждая сессия")
                                : tr("He can't find `claude` on this Mac: without this he sees no sessions",
                                     "Он не нашёл `claude` на этом Mac: без этого сессий не видно"),
                            action: .connectHooks)
        case .outdated:
            return MenuItem(tr("Update the Claude Code connection", "Обновить подключение Claude Code"),
                            sublabel: tr("It was set up by an older version", "Оно настроено прошлой версией"), action: .connectHooks)
        // Still buttons, both: once the user has seen to it, a click says how things stand now.
        case .silent(let why):
            return MenuItem(tr("Nothing arrives from Claude Code", "От Claude Code ничего не приходит"), sublabel: Self.oneLine(why, max: 80),
                            action: .connectHooks)
        case .unreadable(let why):
            return MenuItem(connect, sublabel: Self.oneLine(why, max: 80), action: .connectHooks)
        }
    }

    // MARK: Talking to him

    private var listeningRow: MenuItem {
        let refused = state.refusedHotKeys.contains(.handsFree)
        return MenuItem(tr("Hands-free listening", "Слушать без рук"), sublabel: refused ? taken(.handsFree) : nil,
                        checked: state.handsFree, hotKey: refused ? nil : .handsFree, action: .toggleHandsFree)
    }

    private var chatRow: MenuItem {
        let wanted = state.settings.chatHotKey, key = [wanted, .chatToo].first { !state.refusedHotKeys.contains($0) }
        let why = key == nil ? taken(.chatToo) : key == wanted ? nil
            : tr("macOS uses \(wanted.label) itself", "Сочетание \(wanted.label) занято самой macOS")
        return MenuItem(tr("Type to Tishka", "Написать Тишке"), sublabel: why, hotKey: key, action: .openChat)
    }

    private var examplesMenu: MenuItem {
        let prompts = [
            tr("Lock the screen", "Заблокируй экран"),
            tr("Turn on dark mode", "Включи тёмную тему"),
            tr("What's on port 3000?", "Что на порту 3000?"),
            tr("Copy the text on screen", "Скопируй текст с экрана"),
            tr("Read the QR code on screen", "Прочитай QR-код на экране"),
            tr("Empty the trash", "Очисти корзину"),
        ]
        return MenuItem(tr("What can Tishka do?", "Что умеет Тишка?"),
                        children: prompts.map { MenuItem(tr("“\($0)”", "«\($0)»"), action: .ask($0)) })
    }

    // MARK: Right now

    /// The tiles again, for whoever has no pointer to bring them out with: a keyboard and VoiceOver reach the menu.
    private var sessionsMenu: MenuItem? {
        guard !state.sessions.isEmpty else { return nil }
        return MenuItem(tr("Sessions", "Сессии"), sublabel: state.summary, children: state.sessions.map { tile in
            MenuItem(Self.oneLine(tile.title, max: 60),
                     sublabel: Self.oneLine([tile.status, tile.activity].compactMap { $0 }.joined(separator: " · "), max: 80), action: .openTile(tile.id))
        })
    }

    private var songMenu: MenuItem? {
        guard settings.music, let track = state.track else { return nil }
        let names = [track.name, track.artist].map { Self.oneLine($0, max: 60) }.filter { !$0.isEmpty }
        let title = names.isEmpty ? tr("Now playing", "Сейчас играет") : Self.oneLine(names.joined(separator: " · "), max: 60)
        return MenuItem(title, children: [
            MenuItem(track.playing ? tr("Pause", "Пауза") : tr("Play", "Воспроизвести"), action: .music(.playPause)),
            MenuItem(tr("Next", "Следующий трек"), action: .music(.next)),
            MenuItem(tr("Previous", "Предыдущий трек"), action: .music(.previous)),
        ])
    }

    private var micRow: MenuItem {
        let mute = tr("Mute my mic", "Выключить микрофон")
        if state.mic == .unavailable {
            return MenuItem(mute, sublabel: tr("This mic can't be muted", "Этот микрофон нельзя выключить"), enabled: false)
        }
        let muted = state.mic == .muted, refused = state.refusedHotKeys.contains(.micMute)
        return MenuItem(muted ? tr("Unmute my mic", "Включить микрофон") : mute,
                        sublabel: muted ? tr("An app set to another mic still hears you", "Приложение с другим микрофоном вас всё ещё слышит") : refused ? taken(.micMute) : nil,
                        hotKey: refused ? nil : .micMute, action: .toggleMic)
    }

    private var focusRow: MenuItem {
        func left(_ end: Date) -> Int { max(1, Int((end.timeIntervalSince(state.now) / 60).rounded())) }
        let hint: String
        switch state.focus {
        case .off:
            return MenuItem(tr("Start a focus session", "Начать фокус-сессию"),
                            sublabel: tr("25 min of work, 5 of rest, until you stop it", "25 минут работы, 5 отдыха, пока не остановите"), action: .focus(true))
        case .work(let end): hint = tr("\(left(end)) min left", "Осталось \(left(end)) мин")
        case .rest(let end): hint = tr("Break, \(left(end)) min left", "Перерыв, осталось \(left(end)) мин")
        }
        return MenuItem(tr("Stop focus session", "Остановить фокус-сессию"), sublabel: hint, action: .focus(false))
    }

    // MARK: Leaving

    private var hideRow: MenuItem {
        state.islandVisible
            ? MenuItem(tr("Hide Tishka", "Спрятать Тишку"),
                       sublabel: tr("The menu bar icon brings him back", "Значок в строке меню вернёт его"), action: .showIsland(false))
            : MenuItem(tr("Show Tishka", "Показать Тишку"), action: .showIsland(true))
    }

    // MARK: Building blocks

    /// A row that shows a yes/no setting and, clicked, asks for the other value.
    func tick(_ label: String, _ flag: MenuAction.Flag, sublabel: String? = nil, enabled: Bool = true) -> MenuItem {
        let on = settings[keyPath: flag.keyPath]
        return MenuItem(label, sublabel: sublabel, checked: on, action: enabled ? .setting(.set(flag, !on)) : nil, enabled: enabled)
    }

    /// One of a group in which exactly one is chosen.
    func radio(_ label: String, _ change: MenuAction.Setting, checked: Bool, sublabel: String? = nil, enabled: Bool = true) -> MenuItem {
        MenuItem(label, sublabel: sublabel, checked: checked, action: enabled ? .setting(change) : nil, enabled: enabled)
    }

    private func taken(_ key: HotKey) -> String {
        tr("\(key.label) is taken by another app", "Сочетание \(key.label) занято другим приложением")
    }

    /// Text that came from outside (a song, a provider's complaint), made fit for one menu row:
    /// line breaks and runs of spaces become one space, control and direction-override characters
    /// go, and the rest is cut by Character, never through one. Empty when nothing in it can be seen.
    static func oneLine(_ text: String, max: Int) -> String {
        // A Character is as many scalars as its author likes (one letter under a pile of accents), so
        // counting Characters bounds nothing. The scalars are counted first: sixteen a Character is
        // room for any emoji and any real script.
        let scalars = text.unicodeScalars
        let end = scalars.index(scalars.startIndex, offsetBy: max * 16, limitedBy: scalars.endIndex) ?? scalars.endIndex
        let cut = end != scalars.endIndex
        var head = Substring(scalars[..<end])
        if cut { head = head.dropLast() }   // the Character that count ended in may be half of one

        let words = head.split(whereSeparator: \.isWhitespace)
            .map { String(String.UnicodeScalarView($0.unicodeScalars.filter { !isUnsafe($0) })) }
            .filter { $0.unicodeScalars.contains(where: isVisible) }
        let line = words.joined(separator: " ")
        guard !line.isEmpty, cut || line.count > max else { return line }
        return line.prefix(max).trimmingCharacters(in: .whitespaces) + "…"
    }

    private static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        // U+202A…202E and U+2066…2069 reorder the text around them: a title could dress itself up as something else.
        scalar.properties.generalCategory == .control || (0x202A...0x202E).contains(scalar.value) || (0x2066...0x2069).contains(scalar.value)
    }

    /// Whether a scalar puts anything on the row. Zero-width characters do not, and they stay where they
    /// are (emoji and some scripts are built with them), but a word of nothing else is no word.
    private static func isVisible(_ scalar: Unicode.Scalar) -> Bool {
        // U+2800 is the Braille pattern with no dots: a symbol, drawn as nothing.
        // ponytail: what Unicode itself calls ignorable, plus that one. A font may draw other scalars as
        // nothing (private use, a null notehead); telling those apart means asking the font, which the Core cannot.
        !scalar.properties.isDefaultIgnorableCodePoint && scalar.value != 0x2800
    }
}
