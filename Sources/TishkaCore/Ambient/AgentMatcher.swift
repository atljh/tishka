import Foundation

/// Which coding agent a process is, judged by its arguments.
///
/// These agents have no hooks into Tishka, so they are noticed by their processes. A process is
/// one when the program it runs is named after an agent: the program itself, or the script an
/// interpreter was given. An argument that merely mentions an agent (`vim /src/codex`) is not.
/// How each looks in the process list was read in its own launcher (December 2026).
// ponytail: Codex's windows leave their work to one server they share, so a window counts as at work by the little it
// uses to draw. Codex has hooks of its own by now: they would tell exactly.
public enum AgentMatcher {
    static let commands = ["codex": "Codex", "cursor-agent": "Cursor", "opencode": "OpenCode", "copilot": "Copilot",
                           "gemini": "Gemini", "agy": "Antigravity", "antigravity": "Antigravity"]
    static let interpreters: Set<String> = ["node", "bun", "sh", "bash", "zsh"]
    /// npm gives OpenCode's program the name `opencode.exe` on every system.
    static let suffixes = [".js", ".mjs", ".cjs", ".exe"]
    /// Interpreter options whose value is the next argument, not the script.
    static let valueOptions: Set<String> = ["-r", "--require", "--import", "--loader"]

    /// The agent's name ("Codex", "Cursor"…), or nil when `argv` is not one.
    public static func agent(argv: [String]) -> String? { isServer(argv) ? nil : program(argv) }

    /// The server behind Codex's windows (and its editor extensions). It is nobody's session: it runs on when they are
    /// closed, in the folder of whichever was opened first.
    public static func isServer(_ argv: [String]) -> Bool { argv.contains("app-server") && program(argv) == commands["codex"] }

    private static func program(_ argv: [String]) -> String? {
        guard let program = argv.first, !insideApp(program) else { return nil }
        let command = name(program)
        if let agent = commands[command] { return agent }
        guard let operand = firstOperand(argv.dropFirst()), !insideApp(operand) else { return nil }
        if command == "gh" { return operand == "copilot" ? commands["copilot"] : nil }
        // Cursor's command is `agent`, a name anything may have. Its launcher starts node by that name, with this script.
        if command == "agent" { return operand.contains("/cursor-agent/versions/") ? commands["cursor-agent"] : nil }
        return interpreters.contains(command) ? commands[name(operand)] : nil
    }

    /// Inside an application bundle: the app itself or one of its helpers, never a command-line agent.
    public static func insideApp(_ path: String) -> Bool { path.contains(".app/") }

    private static func name(_ path: String) -> String {
        let name = (path.split(separator: "/").last ?? "").lowercased()
        return suffixes.first(where: name.hasSuffix).map { String(name.dropLast($0.count)) } ?? name
    }

    /// The first argument that is not an option: for an interpreter, its script.
    private static func firstOperand(_ arguments: ArraySlice<String>) -> String? {
        var skipValue = false
        for argument in arguments {
            if skipValue { skipValue = false; continue }
            if argument == "--" { continue }
            guard argument.hasPrefix("-") else { return argument }
            skipValue = valueOptions.contains(argument)
        }
        return nil
    }
}
