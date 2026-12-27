import Foundation

/// What the `tishka` binary does when it is given a command instead of starting the app.
public enum CLI {
    /// Runs a command line.
    /// - Parameters:
    ///   - arguments: the arguments after the program's name.
    ///   - extra: commands the platform's shell adds, by name; each gets the arguments after its name.
    ///     A built-in command of the same name wins.
    /// - Returns: the exit status. nil when there is no command and the app should start: no arguments at all,
    ///   or only options of the system's own (the Finder and Xcode pass some).
    public static func run(_ arguments: [String], extra: [String: ([String]) -> Int32] = [:]) -> Int32? {
        run(arguments, extra: extra, in: Context())
    }

    /// Everything a command touches outside itself. Tests point it at temporary places.
    struct Context {
        var userSettings = Paths.claudeUserSettings
        var projectSettings = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(".claude/settings.json")
        var managedSettings = Paths.claudeManagedSettings
        var socket = Paths.socket
        var claudeVersion: () -> String? = { ClaudeCode.installedVersion() }
        var variables = ProcessInfo.processInfo.environment
        var out: (String) -> Void = { print($0) }
        var err: (String) -> Void = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        var sleep: (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }
    }

    static let program = AppInfo.name.lowercased()

    static func run(_ arguments: [String], extra: [String: ([String]) -> Int32], in context: Context) -> Int32? {
        guard let command = arguments.first else { return nil }
        let rest = Array(arguments.dropFirst())
        switch command {
        case "install", "uninstall":
            guard rest.isEmpty || rest == ["--project"] else { return misused("\(command) [--project]", context) }
            return change(install: command == "install", project: !rest.isEmpty, context)
        case "status":
            return rest.isEmpty ? status(context) : misused("status", context)
        case "fire":
            return fire(rest, context)
        case "demo":
            return rest.isEmpty ? demo(context) : misused("demo", context)
        case "version", "--version":
            context.out("\(AppInfo.name) \(AppInfo.version)")
            return 0
        case "help", "--help", "-h":
            context.out(help(extra))
            return 0
        default:
            if let handler = extra[command] { return handler(rest) }
            if command.hasPrefix("-") { return nil }
            context.err(help(extra))
            return 2
        }
    }

    static func misused(_ usage: String, _ context: Context) -> Int32 {
        context.err(tr("Usage: \(program) \(usage)", "Использование: \(program) \(usage)"))
        return 2
    }

    static func shown(_ url: URL) -> String { Paths.shown(url.path) }

    /// Words with commas between them, on as many lines of 80 characters as it takes; every line after the first starts at column `indent`.
    static func wrapped(_ words: [String], indent: Int) -> String {
        var lines: [String] = []
        for word in words {
            if let last = lines.last, last.count + word.count + 2 <= 80 - indent { lines[lines.count - 1] = last + ", " + word } else { lines.append(word) }
        }
        return lines.joined(separator: ",\n" + String(repeating: " ", count: indent))
    }

    static func help(_ extra: [String: ([String]) -> Int32]) -> String {
        let events = wrapped(samples.map(\.name), indent: 26)
        #if os(Windows)
        let does = tr("he tells you when a coding agent needs you.", "говорит, когда вы нужны ИИ-агенту.")
        #else
        let does = tr("say what you want done on your Mac, and he does it.", "скажите, что сделать на вашем Mac, и он сделает.")
        #endif
        var text = tr("""
            \(AppInfo.name) \(AppInfo.version): \(does)
            This is the terminal's side of him, for connecting your coding agents.

            Usage: \(program) <command>

              install [--project]     connect Claude Code: add \(AppInfo.name)'s hooks to ~/.claude/settings.json
                                      (--project: to .claude/settings.json in this folder)
              uninstall [--project]   take them out again; nothing else in the file changes
              status                  are the hooks installed, and is \(AppInfo.name) listening?
              fire <event> [--session id] [--project name]
                                      send him one sample event:
                                      \(events),
                                      or a hook's own name (Stop, PreToolUse, Notification…)
              demo                    play a short story of two sessions on the island
              version                 print the version
              help                    print this

            Without a command, \(program) starts the app.
            """, """
            \(AppInfo.name) \(AppInfo.version): \(does)
            Здесь, в терминале, к нему подключают ИИ-агентов.

            Использование: \(program) <команда>

              install [--project]     подключить Claude Code: добавить хуки Тишки в ~/.claude/settings.json
                                      (--project: в .claude/settings.json этой папки)
              uninstall [--project]   убрать их; остальное в файле не меняется
              status                  установлены ли хуки и слушает ли Тишка
              fire <событие> [--session id] [--project имя]
                                      послать ему одно пробное событие:
                                      \(events),
                                      либо имя самого хука (Stop, PreToolUse, Notification…)
              demo                    разыграть на острове короткую историю двух сессий
              version                 показать версию
              help                    показать эту справку

            Без команды \(program) запускает приложение.
            """)
        if !extra.isEmpty {
            text += "\n\n" + tr("Also: \(extra.keys.sorted().joined(separator: ", "))", "Ещё: \(extra.keys.sorted().joined(separator: ", "))")
        }
        return text
    }

    // MARK: install, uninstall

    static func change(install: Bool, project: Bool, _ context: Context) -> Int32 {
        let file = project ? context.projectSettings : context.userSettings
        // Somebody else's repository can hold a link to any file of the user's, and a backup of that would stay in the repository.
        if project, [file.deletingLastPathComponent(), file].contains(where: isLink) {
            context.err(tr("Reached through a link, so it was left alone: \(shown(file))", "Путь ведёт через ссылку, файл не тронут: \(shown(file))"))
            return 1
        }
        let version = install ? context.claudeVersion() : nil
        do {
            let outcome = try install ? HooksInstaller.install(file: file, socket: context.socket, claudeVersion: version) : HooksInstaller.uninstall(file: file)
            switch outcome {
            case .unchanged:
                context.out(tr("\(shown(file)): nothing to change", "\(shown(file)): менять нечего"))
            case .changed(let backup):
                if let backup { context.out(tr("Backup: \(shown(backup))", "Резервная копия: \(shown(backup))")) }
                context.out(install ? tr("Hooks installed into \(shown(file))", "Хуки установлены в \(shown(file))")
                                    : tr("Hooks removed from \(shown(file))", "Хуки убраны из \(shown(file))"))
            }
        } catch {
            context.err("\(error)")
            return 1
        }
        guard install else { return 0 }
        let status = HooksInstaller.status(file: file, socket: context.socket, claudeVersion: version)
        if let note = heldBack(version, installed: status.events) { context.out(note) }
        if status.disableAllHooks { context.out(switchedOff(file)) }
        if !EventServer.ping(socket: context.socket) {
            context.out(tr("\(AppInfo.name) is not running yet: start him and your sessions will show up.",
                           "Тишка ещё не запущен: запустите его, и сессии появятся."))
        }
        return 0
    }

    /// Also when it leads nowhere yet.
    private static func isLink(_ file: URL) -> Bool { (try? FileManager.default.destinationOfSymbolicLink(atPath: file.path)) != nil }

    /// Says which of our hooks are in no file because of the Claude Code that is installed. nil when none are.
    /// - Parameter installed: the events that do have a hook of ours.
    static func heldBack(_ version: String?, installed: [String]) -> String? {
        let missing = HooksInstaller.events.filter { !HooksInstaller.events(for: version).contains($0) && !installed.contains($0) }
        guard let newest = missing.compactMap({ HooksInstaller.since[$0] }).max(by: { $0.lexicographicallyPrecedes($1) }) else { return nil }
        let names = missing.joined(separator: ", "), needed = newest.map(String.init).joined(separator: ".")
        if let yours = version.flatMap(HooksInstaller.version)?.map(String.init).joined(separator: ".") {
            return tr("Left out for now: \(names). That takes Claude Code \(needed) or newer, and yours is \(yours). After an update, run `\(program) install` again.",
                      "Пока без \(names): нужен Claude Code \(needed) или новее, а у вас \(yours). После обновления запустите `\(program) install` ещё раз.")
        }
        return tr("Left out for now: \(names). That takes Claude Code \(needed) or newer, and `claude --version` gave no answer (is `claude` on your PATH?). Once it does, run `\(program) install` again.",
                  "Пока без \(names): нужен Claude Code \(needed) или новее, а `claude --version` не ответил (есть ли `claude` в PATH?). Когда ответит, запустите `\(program) install` ещё раз.")
    }

    /// Says what the file says. Whether it holds is Claude Code's to decide: a project's settings can overrule the user's.
    static func switchedOff(_ file: URL) -> String {
        tr("\(shown(file)) switches all hooks off (\"disableAllHooks\": true), \(AppInfo.name)'s included.",
           "\(shown(file)) выключает все хуки (\"disableAllHooks\": true), и хуки Тишки тоже.")
    }

    // MARK: status

    /// Always succeeds: it reports, it does not judge.
    static func status(_ context: Context) -> Int32 {
        let version = context.claudeVersion()
        var installed: [String] = []
        let project = context.projectSettings == context.userSettings ? [] : [(context.projectSettings, " --project")]      // in the home folder they are one
        for (file, flag) in [(context.userSettings, "")] + project {
            let status = HooksInstaller.status(file: file, socket: context.socket, claudeVersion: version)
            switch status.state {
            case .noFile: context.out(tr("\(shown(file)): no settings file", "\(shown(file)): файла настроек нет"))
            case .notInstalled: context.out(tr("\(shown(file)): no \(AppInfo.name) hooks", "\(shown(file)): хуков Тишки нет"))
            case .installed: context.out(tr("\(shown(file)): hooks installed", "\(shown(file)): хуки установлены"))
            case .outdated:
                context.out(tr("\(shown(file)): hooks installed, but out of date. Run `\(program) install\(flag)` to update them.",
                               "\(shown(file)): хуки установлены, но устарели. Обновите их: `\(program) install\(flag)`."))
            case .unreadable(let why): context.out(why)
            }
            installed += status.events
            if status.disableAllHooks { context.out(switchedOff(file)) }
        }
        if let managed = context.managedSettings {
            let status = HooksInstaller.status(file: managed, socket: context.socket, claudeVersion: version)
            if status.disableAllHooks { context.out(switchedOff(managed)) }
            if status.allowManagedHooksOnly {
                context.out(tr("\(shown(managed)) allows only your organization's hooks (\"allowManagedHooksOnly\": true): \(AppInfo.name)'s will not run.",
                               "\(shown(managed)) разрешает только хуки организации (\"allowManagedHooksOnly\": true): хуки Тишки работать не будут."))
            }
        }
        context.out(EventServer.ping(socket: context.socket)
            ? tr("\(AppInfo.name) is running: he answers at \(shown(context.socket))", "Тишка запущен: отвечает на \(shown(context.socket))")
            : tr("\(AppInfo.name) is not running: nothing answers at \(shown(context.socket))", "Тишка не запущен: на \(shown(context.socket)) никто не отвечает"))
        // Hooks of every settings file run, so an event is missing only when no file has it.
        if !installed.isEmpty, let note = heldBack(version, installed: installed) { context.out(note) }
        context.out(tr("Hooks stay silent in a folder Claude Code does not trust yet.", "В папке, которой Claude Code ещё не доверяет, хуки молчат."))
        return 0
    }
}
