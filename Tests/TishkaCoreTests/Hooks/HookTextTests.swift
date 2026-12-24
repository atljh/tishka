import Foundation
import Testing
@testable import TishkaCore

@Suite struct HookTextTests {
    // MARK: Redaction

    @Test(arguments: [
        // names anywhere, whatever the form
        ("export SECRET_KEY_BASE=abc && ls", "export SECRET_KEY_BASE=*** && ls"),
        ("https://api.example.com/x?a=1&access_token=abc&b=2", "https://api.example.com/x?a=1&access_token=***"),
        ("--client-secret abc next", "--client-secret *** next"),
        ("пароль password=секрет дальше", "пароль password=*** дальше"),
        // quoted values, over several words too
        ("export API_KEY=\"abc def\" && ls", "export API_KEY=*** && ls"),
        ("mysql --password 'two words' db", "mysql --password *** db"),
        ("X_TOKEN='abc';ls", "X_TOKEN=***;ls"),
        ("echo \"password=abc\" done", "echo \"password=***\" done"),
        // a flag followed by another flag took no value
        ("mysql -ppass -u root", "mysql -ppass -u root"),
        ("cmd --no-auth --verbose file", "cmd --no-auth --verbose file"),
        // headers
        ("curl -H \"X-Api-Key: abc123\" https://x", "curl -H \"X-Api-Key: ***\" https://x"),
        ("curl -H 'Authorization: Digest username=u, realm=r' x", "curl -H 'Authorization: Digest ***' x"),
        ("curl -H \"X-Custom: Bearer abc\" x", "curl -H \"X-Custom: Bearer ***\" x"),
        ("curl --header \"Proxy-Authorization: Basic dXNlcg==\" x", "curl --header \"Proxy-Authorization: Basic ***\" x"),
        ("Authorization: ApiKey abc tail", "Authorization: *** *** tail"),
        ("Authorization: abc123 tail", "Authorization: *** tail"),
        ("echo Basic QWxhZGRpbjpvcGVuIHNlc2FtZQ==", "echo Basic ***"),
        // -u
        ("curl -u sk_live_abc: https://x", "curl -u *** https://x"),
        ("git push -u origin main", "git push -u origin main"),
        ("curl --user name:pw x", "curl --user *** x"),
        // URLs
        ("psql postgres://app:pw@db.internal:5432/app", "psql postgres://***@db.internal:5432/app"),
        ("open https://example.com/@user/x", "open https://example.com/@user/x"),
        ("git clone 'https://tok@github.com/o/r'", "git clone 'https://***@github.com/o/r'"),
        // tokens that give themselves away
        ("echo ghp_abcdefghijklmnopqrstuvwxyz0123456789", "echo ghp_***"),
        ("gh auth login github_pat_11ABCDEFG0_abcdef", "gh auth login github_pat_***"),
        ("use sk-ant-api03-abcdefghijklmnopqrstuvwx now", "use sk-*** now"),
        ("slack xoxb-123-456-abcdef", "slack xoxb-***"),
        ("aws AKIAIOSFODNN7EXAMPLE x", "aws AKIA*** x"),
        ("the task-list and risk-assessment-framework-version-2 stay", "the task-list and risk-assessment-framework-version-2 stay"),
        ("sk-short stays", "sk-short stays"),
        // names that are not secrets, and prose
        ("git log --author \"Jane Doe\"", "git log --author \"Jane Doe\""),
        ("fix token: handle empty input", "fix token: handle empty input"),
        ("the key is under the mat", "the key is under the mat"),
        ("configure Basic authentication for nginx", "configure Basic authentication for nginx"),
        ("", ""),
        ("   ", "   "),
    ])
    func redacts(_ input: String, _ expected: String) {
        #expect(HookText.redact(input) == expected)
    }

    @Test func redactingTwiceChangesNothing() throws {
        for vector in try ReferenceGoldenTests.lines("reference-golden") where vector["fn"]?.string == "redact" {
            let once = HookText.redact(try #require(vector["in"]?.string))
            #expect(HookText.redact(once) == once)
        }
    }

    @Test func secretNames() {
        for name in ["API_KEY", "token", "--client-secret", "PGPASSWORD", "passwd", "Authorization", "x-auth", "oauth2", "authority"] {
            #expect(HookText.isSecretName(name[...]), "\(name)")
        }
        for name in ["author", "--author", "co-authors", "name", "path", "user", "authored-by"] {
            #expect(!HookText.isSecretName(name[...]), "\(name)")
        }
    }

    // MARK: One line

    @Test func tidyMakesOneCleanLine() {
        #expect(HookText.tidy("  a\n\tb\u{00A0} c  ") == "a b c")
        #expect(HookText.tidy("rm\u{202E}fr- \u{0007}x\u{001B}[31m") == "rmfr- x[31m")
        #expect(HookText.tidy("👩‍👩‍👧‍👦 ok") == "👩‍👩‍👧‍👦 ok")       // joiners inside an emoji stay
        #expect(HookText.tidy("\n \t") == "")
        #expect(HookText.tidy("one  two three", limit: 9) == "one two")      // "t" would be the start of a word
        #expect(HookText.tidy("one two   three", limit: 7) == "one two")
        #expect(HookText.tidy("onetwothree", limit: 4) == "onet")
        #expect(HookText.tidy("   ", limit: 0) == "")
    }

    @Test func cutsByCharacter() {
        #expect(HookText.clip("abcdef", to: 3) == "abc…")
        #expect(HookText.clip("abc", to: 3) == "abc")
        #expect(HookText.clip("👩‍👩‍👧‍👦👩‍👩‍👧‍👦👩‍👩‍👧‍👦", to: 2) == "👩‍👩‍👧‍👦👩‍👩‍👧‍👦…")
        #expect(HookText.head("one two three", 9) == "one two")       // "thr" would be half a word
        #expect(HookText.head("onetwothree", 4) == "onet")
        #expect(HookText.head("short", 9) == "short")
    }

    @Test func basenames() {
        #expect(HookText.basename("/a/b/c.txt") == "c.txt")
        #expect(HookText.basename("C:\\work\\proj\\") == "proj")
        #expect(HookText.basename("/") == "")
        #expect(HookText.basename("") == "")
        #expect(HookText.basename("plain") == "plain")
    }

    // MARK: Titles

    @Test func titleLeavesOutTaggedBlocks() {
        #expect(HookText.title(prompt: "<pasted_content id=\"1\">\nline one\nline two\n</pasted_content id=\"1\">\nwhy does this fail?") == "why does this fail?")
        #expect(HookText.title(prompt: "fix it <system-reminder>\nnever mind\n</system-reminder>") == "fix it")
        #expect(HookText.title(prompt: "<a>x</a><b>y</b>") == "")
        #expect(HookText.title(prompt: "привет <b>мир</b> и всё") == "привет и всё")
        #expect(HookText.title(prompt: "keep a <> b") == "keep a <> b")
        #expect(HookText.title(prompt: "a <b <x>y</x> c> d") == "a d")
    }

    @Test func titleIsMaskedThenCut() {
        let title = HookText.title(prompt: String(repeating: "x", count: 40) + " password=hunter2hunter2hunter2 and more words after it")
        #expect(title == String(repeating: "x", count: 40) + " password=*** and mo")
        #expect(title.count == 60)
    }

    /// A block that opens early and closes megabytes later still goes whole: the title is what was typed.
    @Test func longPromptsStayCheap() {
        let paste = String(repeating: "log line with <b>tags</b> and <unclosed stuff\n", count: 60_000)       // about 2.8 MB
        let started = Date()
        #expect(HookText.title(prompt: "<pasted_content id=\"7\">\n\(paste)</pasted_content id=\"7\">\nwhat went wrong here?") == "what went wrong here?")
        #expect(HookText.title(prompt: String(repeating: "<a>", count: 400_000) + " tail") == "tail")
        #expect(HookText.title(prompt: String(repeating: "<", count: 1_000_000)).count == 60)
        #expect(HookText.redact(String(repeating: "key", count: 300_000)).count == 900_000)
        #expect(HookText.redact(String(repeating: "a=", count: 300_000) + " token=x").hasSuffix("token=***"))
        #expect(Date().timeIntervalSince(started) < 20, "something here is no longer linear")
    }
}
