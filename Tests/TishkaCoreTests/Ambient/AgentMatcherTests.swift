import Foundation
import Testing
@testable import TishkaCore

@Suite struct AgentMatcherTests {
    private func agent(_ command: String) -> String? {
        AgentMatcher.agent(argv: command.split(separator: " ").map(String.init))
    }

    @Test func theReferenceSixLinesClassifyAsThere() {
        #expect(agent("/opt/homebrew/bin/codex --model gpt-5") == "Codex")
        #expect(agent("node /usr/local/bin/opencode") == "OpenCode")
        #expect(agent("/Users/me/.local/bin/cursor-agent") == "Cursor")
        #expect(agent("/Applications/Codex.app/Contents/MacOS/Codex") == nil)
        #expect(agent("vim codex-notes.md") == nil)
        #expect(agent("copilot") == "Copilot")
    }

    @Test func eachAgentAsItLooksInTheProcessList() {
        // Codex: Homebrew's binary, npm's launcher script, the native binary that launcher starts.
        #expect(agent("codex") == "Codex")
        #expect(agent("node /opt/homebrew/bin/codex --full-auto") == "Codex")
        #expect(agent("node /opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js exec fix-the-tests") == "Codex")
        #expect(agent("/opt/homebrew/lib/node_modules/@openai/codex/vendor/aarch64-apple-darwin/codex/codex --model gpt-5.1-codex") == "Codex")
        // Cursor's agent: its launcher runs a bundled node under the launcher's own name, or stays as a shell script.
        #expect(agent("cursor-agent --use-system-ca /Users/me/.local/share/cursor-agent/versions/2025.09.04-fc40cd1/index.js") == "Cursor")
        #expect(agent("/bin/bash /Users/me/.local/bin/cursor-agent -p review") == "Cursor")
        // OpenCode: a native binary (checked on this Mac: Homebrew 2.3.2), or npm's node launcher.
        #expect(agent("opencode") == "OpenCode")
        #expect(agent("/opt/homebrew/Cellar/opencode/2.3.2/bin/opencode run tidy") == "OpenCode")
        #expect(agent("/Users/me/.opencode/bin/opencode") == "OpenCode")
        #expect(agent("bun /Users/me/.bun/bin/opencode") == "OpenCode")
        // Copilot CLI: a node script, and the gh command that runs it.
        #expect(agent("node /opt/homebrew/bin/copilot --allow-all-tools") == "Copilot")
        #expect(agent("/Users/me/.npm/_npx/1a2b/node_modules/.bin/copilot") == "Copilot")
        #expect(agent("gh copilot suggest") == "Copilot")
    }

    @Test func whatTheReferenceMissedIsFound() {
        #expect(agent("node --no-warnings /path/opencode") == "OpenCode", "interpreter options before the script")
        #expect(agent("node --require ./trace.js /usr/local/bin/codex") == "Codex", "an option that takes a value")
        #expect(agent("node -- /usr/local/bin/codex") == "Codex")
        #expect(agent("/usr/local/bin/Codex") == "Codex", "the case of the name does not matter")
        #expect(agent("zsh /Users/me/bin/copilot") == "Copilot")
    }

    @Test func anArgumentThatOnlyMentionsAnAgentIsNotOne() {
        #expect(agent("vim /src/codex") == nil)
        #expect(agent("cat /usr/local/bin/copilot") == nil)
        #expect(agent("ls -la /opt/homebrew/bin/opencode") == nil)
        #expect(agent("node /src/codex/server.js") == nil, "a project folder named like an agent")
        #expect(agent("node server.js /usr/local/bin/codex") == nil, "only the script counts, not what is passed to it")
        #expect(agent("git clone https://github.com/openai/codex") == nil)
        #expect(agent("node /usr/local/bin/npm exec codex") == nil)
        #expect(agent("gh pr list --search copilot") == nil)
        #expect(agent("gh") == nil)
        #expect(agent("bash -c codex-login") == nil)
    }

    @Test func lookalikesAndAppsAreNotAgents() {
        #expect(agent("codex-notes") == nil)
        #expect(agent("/usr/local/bin/opencode-helper") == nil)
        #expect(agent("/Users/me/.vscode/extensions/github.copilot-1.300.0/dist/copilot-language-server --stdio") == nil)
        #expect(agent("node /Users/me/.vscode/extensions/github.copilot-chat/dist/extensionHost.js") == nil)
        #expect(agent("/Applications/Cursor.app/Contents/MacOS/Cursor") == nil)
        #expect(agent("/Applications/Copilot.app/Contents/MacOS/copilot") == nil, "inside an app bundle, whatever its name")
        #expect(agent("node /Applications/Cursor.app/Contents/Resources/app/bin/cursor-agent") == nil)
        #expect(agent("claude") == nil, "Claude Code reports through its hooks")
        #expect(agent("-zsh") == nil)
        #expect(AgentMatcher.agent(argv: []) == nil)
        #expect(AgentMatcher.agent(argv: [""]) == nil)
        #expect(AgentMatcher.agent(argv: ["node"]) == nil)
    }

    @Test func aPathWithSpacesIsOneArgument() {
        #expect(AgentMatcher.agent(argv: ["/Users/me/My Tools/codex", "--model", "gpt-5"]) == "Codex")
        #expect(AgentMatcher.agent(argv: ["node", "/Users/me/My Tools/opencode"]) == "OpenCode")
        #expect(AgentMatcher.agent(argv: ["/Applications/My Editor.app/Contents/MacOS/codex"]) == nil)
    }

    @Test func insideAppIsAboutBundles() {
        #expect(AgentMatcher.insideApp("/Applications/Codex.app/Contents/Resources/codex"))
        #expect(!AgentMatcher.insideApp("/opt/homebrew/bin/codex"))
        #expect(!AgentMatcher.insideApp("/Users/me/my.apps/codex"))
    }
}
