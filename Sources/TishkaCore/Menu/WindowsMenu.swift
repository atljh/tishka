import Foundation

/// The menu of his icon beside the clock on Windows: `buildMenu` for a Tishka who follows coding sessions and does nothing else yet.
/// Only what works there is in it.
public func buildWindowsMenu(_ state: MenuState) -> [MenuItem] {
    let settings = state.settings, builder = MenuBuilder(state: state)
    var rows: [MenuItem] = []

    let connect = tr("Connect Claude Code", "Подключить Claude Code")
    switch state.hooks {
    case .connected: break
    case .notConnected:
        rows += [MenuItem(connect, sublabel: state.claudeFound ? nil : tr("`claude` was not found", "`claude` не найден"), action: .connectHooks), .separator]
    case .outdated:
        rows += [MenuItem(tr("Update the Claude Code connection", "Обновить подключение Claude Code"), action: .connectHooks), .separator]
    case .silent(let why), .unreadable(let why):
        rows += [MenuItem(connect, sublabel: MenuBuilder.oneLine(why, max: 80), action: .connectHooks), .separator]
    }

    if !state.sessions.isEmpty {
        rows += state.sessions.map { MenuItem(MenuBuilder.oneLine($0.title, max: 50), sublabel: MenuBuilder.oneLine($0.status, max: 40), action: .openTile($0.id)) }
        rows.append(.separator)
    }

    let look = settings.look
    let forms = MascotForm.allCases.map { builder.radio($0.name, .form($0.rawValue), checked: look.form == $0) }
    let colors = [builder.radio(tr("His own", "Собственный"), .accent(""), checked: look.accent == nil)]
        + AccentPreset.all.map { builder.radio($0.name, .accent($0.id), checked: settings.accent == $0.id) }
    rows += [MenuItem(tr("Appearance", "Внешний вид"), children: forms),
             MenuItem(tr("Colour", "Цвет"), children: colors)]

    let chosen = Language(rawValue: settings.language)?.rawValue ?? "system"
    var more = [builder.tick(tr("Show AI coding sessions", "Показывать сессии ИИ-агентов"), .sessions),
                builder.tick(tr("Sound effects", "Звуки"), .sounds),
                builder.tick(tr("Keep the PC awake while AI works", "Не давать ПК уснуть, пока работает ИИ"), .awake)]
    if state.loginItem != .unavailable {
        let on = state.loginItem == .on
        more.append(MenuItem(tr("Launch at sign-in", "Запускать при входе в систему"), checked: on, action: .launchAtLogin(!on)))
    }
    more += [.separator, MenuItem(tr("Language", "Язык"), children: [(tr("System", "Как в системе"), "system"), ("English", "en"), ("Русский", "ru")]
        .map { builder.radio($0.0, .language($0.1), checked: chosen == $0.1) })]
    switch state.hooks {
    case .connected, .outdated, .silent:
        more += [.separator, MenuItem(tr("Disconnect Claude Code", "Отключить Claude Code"), action: .disconnectHooks)]
    case .notConnected, .unreadable: break
    }
    rows += [MenuItem(tr("Settings", "Настройки"), children: more),
             MenuItem(tr("Help", "Справка"), children: [MenuItem("GitHub", action: .open(AppInfo.repoURL)), MenuItem(tr("Show the log", "Показать журнал"), action: .showLog)]),
             MenuItem(tr("Make Tishka dance", "Пусть Тишка станцует"), action: .dance),
             .separator,
             state.islandVisible ? MenuItem(tr("Hide Tishka", "Спрятать Тишку"), action: .showIsland(false)) : MenuItem(tr("Show Tishka", "Показать Тишку"), action: .showIsland(true)),
             MenuItem(tr("Quit Tishka (v\(state.version))", "Завершить Тишку (v\(state.version))"), action: .quit)]
    return rows
}
