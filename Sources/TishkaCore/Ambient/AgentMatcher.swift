import Foundation

/// Which coding agent a process is, judged by its arguments.
///
/// These agents have no hooks into Tishka, so they are noticed by their processes. A process is
/// one when the program it runs is named after an agent: the program itself, or the script an
/// interpreter was given. An argument that merely mentions an agent (`vim /src/codex`) is not.
// ponytail: the table holds the plain command names. How each CLI really looks in the process
// list was checked on a live install for OpenCode only; add a vendor binary's name here when one turns up.
public enum AgentMatcher {
    static let commands = ["codex": "Codex", "cursor-agent": "Cursor", "opencode": "OpenCode", "copilot": "Copilot"]
    static let interpreters: Set<String> = ["node", "bun", "sh", "bash", "zsh"]
    static let scriptSuffixes = [".js", ".mjs", ".cjs"]
    /// Interpreter options whose value is the next argument, not the script.
    static let valueOptions: Set<String> = ["-r", "--require", "--import", "--loader"]

    /// The agent's name ("Codex", "Cursor", "OpenCode", "Copilot"), or nil when `argv` is not one.
    public static func agent(argv: [String]) -> String? {
        guard let program = argv.first, !insideApp(program) else { return nil }
        let command = baseName(program)
        if let agent = commands[command] { return agent }
        guard let operand = firstOperand(argv.dropFirst()), !insideApp(operand) else { return nil }
        if command == "gh" { return operand == "copilot" ? commands["copilot"] : nil }
        guard interpreters.contains(command) else { return nil }
        var script = baseName(operand)
        if let suffix = scriptSuffixes.first(where: { script.hasSuffix($0) }) { script.removeLast(suffix.count) }
        return commands[script]
    }

    /// Inside an application bundle: the app itself or one of its helpers, never a command-line agent.
    public static func insideApp(_ path: String) -> Bool { path.contains(".app/") }

    private static func baseName(_ path: String) -> String {
        (path.split(separator: "/").last.map(String.init) ?? "").lowercased()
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
