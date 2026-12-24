import Foundation

/// `fire` and `demo`: made-up hook payloads sent through the socket, the way a hook's curl sends real ones.
extension CLI {
    /// The reference's samples (spec 7) with our dance, and one each for the two events we added and for a notification.
    static let samples: [(name: String, payload: JSONValue)] = [
        ("listening", ["hook_event_name": "UserPromptSubmit", "prompt": "make the header sticky"]),
        ("reading", ["hook_event_name": "PreToolUse", "tool_name": "Read", "tool_input": ["file_path": "/repo/src/components/Header.tsx"]]),
        ("searching", ["hook_event_name": "PreToolUse", "tool_name": "Grep", "tool_input": ["pattern": "useSticky"]]),
        ("typing", ["hook_event_name": "PreToolUse", "tool_name": "Edit", "tool_input": ["file_path": "/repo/src/components/Header.tsx"]]),
        ("running", ["hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": ["command": "npm run test -- --watch=false Header"]]),
        ("thinking", ["hook_event_name": "PreToolUse", "tool_name": "TodoWrite", "tool_input": [:]]),
        ("error", ["hook_event_name": "PostToolUseFailure", "tool_name": "Bash", "error": "exit 1"]),
        ("needs_attention", ["hook_event_name": "PermissionRequest", "tool_name": "Bash"]),
        ("done", ["hook_event_name": "Stop"]),
        ("failed_turn", ["hook_event_name": "StopFailure"]),
        ("dance", ["hook_event_name": .string(HookMapper.danceEvent)]),
        ("subagent_start", ["hook_event_name": "SubagentStart", "agent_id": "fire-agent"]),
        ("subagent_stop", ["hook_event_name": "SubagentStop", "agent_id": "fire-agent"]),
        ("session_end", ["hook_event_name": "SessionEnd", "reason": "other"]),
        ("interrupt", ["hook_event_name": "Interrupt", "source": "user", "reason": "stop"]),
        ("notification", ["hook_event_name": "Notification", "message": "Claude needs your permission to use Bash", "notification_type": "permission_prompt"]),
    ]

    /// A mood's name or a hook's own name, for a sample.
    static let aliases = [
        "working": "typing", "failed": "error", "needsYou": "needs_attention",
        "UserPromptSubmit": "listening", "PreToolUse": "typing", "PostToolUseFailure": "error", "PermissionRequest": "needs_attention",
        "Notification": "notification", "Stop": "done", "StopFailure": "failed_turn", "SubagentStart": "subagent_start",
        "SubagentStop": "subagent_stop", "SessionEnd": "session_end", "Interrupt": "interrupt", HookMapper.danceEvent: "dance",
    ]

    /// The payload `fire <name>` sends. nil for a name we have no sample for.
    static func sample(_ name: String, session: String, project: String?) -> JSONValue? {
        guard let sample = samples.first(where: { $0.name == aliases[name] ?? name })?.payload else { return nil }
        var payload: JSONValue = ["session_id": .string(session)]
        for member in sample.members ?? [] { payload[member.key] = .some(member.value) }
        // The island names a tile after the folder, so a made-up folder is enough to get one.
        if let project { payload["cwd"] = .some(.string("/" + project)) }
        return payload
    }

    /// Posts one payload as a hook would, from the app this command runs in. nil: nobody answers.
    static func post(_ payload: JSONValue, _ context: Context) -> SocketClient.Reply? {
        SocketClient.request("POST", "/event", body: Data(payload.serialized().utf8),
                             headers: [(AppInfo.appHeader, context.variables["__CFBundleIdentifier"] ?? ""),
                                       (AppInfo.termHeader, context.variables["TERM_PROGRAM"] ?? "")],
                             socket: context.socket)
    }

    static func notRunning(_ context: Context) -> Int32 {
        context.err(tr("\(AppInfo.name) is not running: nothing answers at \(shown(context.socket)). Start him first.",
                       "Тишка не запущен: на \(shown(context.socket)) никто не отвечает. Сначала запустите его."))
        return 1
    }

    static func fire(_ arguments: [String], _ context: Context) -> Int32 {
        var name: String?, session = "fire-session", project: String?, rest = arguments[...]
        while let argument = rest.popFirst() {
            switch argument {
            case "--session", "--project":
                guard let value = rest.popFirst() else { return fireMisused(context) }
                if argument == "--session" { session = value } else { project = value }
            default:
                guard name == nil, !argument.hasPrefix("--") else { return fireMisused(context) }
                name = argument
            }
        }
        guard let name, HookMapper.session(.string(session)) != nil, let payload = sample(name, session: session, project: project) else {
            return fireMisused(context)
        }
        guard let reply = post(payload, context) else { return notRunning(context) }
        context.out("\(payload["hook_event_name"]?.string ?? name) -> \(reply.status) \(reply.body)")
        return 0
    }

    private static func fireMisused(_ context: Context) -> Int32 {
        let status = misused(tr("fire <event> [--session id] [--project name]", "fire <событие> [--session id] [--project имя]"), context)
        let names = samples.map(\.name)
        context.err(tr("""
            Events: \(wrapped(names, indent: 8)),
                    or a hook's own name (Stop, PreToolUse, Notification…).
            A session id is up to 128 letters, digits and signs, without spaces.
            """, """
            События: \(wrapped(names, indent: 9)),
                     либо имя самого хука (Stop, PreToolUse, Notification…).
            Идентификатор сессии: до 128 букв, цифр и знаков без пробелов.
            """))
        return status
    }

    // MARK: demo

    /// A short story for screen recordings and for seeing the island alive: two sessions work side by side,
    /// tests fail and pass, one session asks, a pull request appears, both finish, he dances, both leave.
    static let story: [(session: String, hold: TimeInterval, payload: JSONValue)] = {
        let api = "demo-api", web = "demo-web"
        func tool(_ event: String, _ tool: String, _ input: JSONValue, _ more: JSONValue = [:]) -> JSONValue {
            var payload: JSONValue = ["hook_event_name": .string(event), "tool_name": .string(tool), "tool_input": input]
            for member in more.members ?? [] { payload[member.key] = .some(member.value) }
            return payload
        }
        let login: JSONValue = ["file_path": "/demo/api/src/login.ts"], header: JSONValue = ["file_path": "/demo/web/src/Header.tsx"]
        let tests: JSONValue = ["command": "npm test"], add: JSONValue = ["command": "npm install sticky-header"]
        return [
            (api, 1.5, ["hook_event_name": "UserPromptSubmit", "prompt": "add rate limiting to the login endpoint"]),
            (api, 1.2, tool("PreToolUse", "Read", login)),
            (web, 1.2, ["hook_event_name": "UserPromptSubmit", "prompt": "make the header sticky"]),
            (api, 1.5, tool("PreToolUse", "Edit", login)),
            (web, 1.5, tool("PreToolUse", "Edit", header)),
            (api, 1.5, tool("PreToolUse", "Bash", tests)),
            (api, 2.5, tool("PostToolUseFailure", "Bash", tests, ["error": "exit 1"])),
            (api, 1.5, tool("PreToolUse", "Edit", login)),
            (api, 1.2, tool("PreToolUse", "Bash", tests)),
            (api, 1.5, tool("PostToolUse", "Bash", tests, ["tool_response": ["stdout": "12 passed"]])),
            (web, 4.0, tool("PermissionRequest", "Bash", add)),
            (web, 1.5, tool("PostToolUse", "Bash", add, ["tool_response": ["stdout": "added 1 package"]])),
            (api, 2.0, tool("PostToolUse", "Bash", ["command": "gh pr create --fill"], ["tool_response": ["stdout": "https://github.com/demo/api/pull/42"]])),
            (api, 2.5, ["hook_event_name": "Stop"]),
            (web, 2.5, ["hook_event_name": "Stop"]),
            (api, 6.0, ["hook_event_name": .string(HookMapper.danceEvent)]),
            // As if the user had closed them: a session that ends by itself leaves a tile until it has been seen.
            (api, 0.3, ["hook_event_name": "SessionEnd", "reason": "prompt_input_exit"]),
            (web, 0, ["hook_event_name": "SessionEnd", "reason": "prompt_input_exit"]),
        ]
    }()

    static func demo(_ context: Context) -> Int32 {
        for step in story {
            var payload: JSONValue = ["session_id": .string(step.session), "cwd": .string("/demo/" + step.session.dropFirst("demo-".count))]
            for member in step.payload.members ?? [] { payload[member.key] = .some(member.value) }
            guard post(payload, context) != nil else { return notRunning(context) }
            context.out("\(step.session): \([payload["hook_event_name"], payload["tool_name"]].compactMap { $0?.string }.joined(separator: " "))")
            if step.hold > 0 { context.sleep(step.hold) }
        }
        return 0
    }
}
