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

    @Test(arguments: [
        // more names, and several secrets in one word
        ("https://s3.example.com/f?X-Amz-Date=1&X-Amz-Signature=abc", "https://s3.example.com/f?X-Amz-Date=1&X-Amz-Signature=***"),
        ("https://blob.example.com/f?sv=2026&sig=a%2Fb", "https://blob.example.com/f?sv=2026&sig=***"),
        ("export DB_PWD=abc && ls", "export DB_PWD=*** && ls"),
        ("пароль=абв токен=где", "пароль=*** токен=***"),
        ("TOKEN=\"a\";PASSWORD=\"b\" ls", "TOKEN=***;PASSWORD=*** ls"),
        ("TOKEN=\"a b\";PASSWORD=c ls", "TOKEN=***;PASSWORD=*** ls"),
        ("open https://user:pw@example.com/x?token=abc", "open https://***@example.com/x?token=***"),
        // JSON, plain and inside a shell's quotes
        (#"-d '{"user":"me","password":"hunter two","n":1}' x"#, #"-d '{"user":"me","password":***,"n":1}' x"#),
        (#"{"api_key": "abc", "token": "d e", "n": 1}"#, #"{"api_key": ***, "token": ***, "n": 1}"#),
        (#"-d "{\"password\":\"x\"}" url"#, #"-d "{\"password\":***" url"#),
        (#"{token:"abc",n:1}"#, "{token:***,n:1}"),
        // headers in all the ways they are attached
        ("http x X-Api-Key:abc123 n=1", "http x X-Api-Key:*** n=1"),
        ("http x Authorization:\"Bearer abc\" n=1", "http x Authorization:*** n=1"),
        ("Authorization:Bearer abc tail", "Authorization:Bearer *** tail"),
        ("curl -H\"Authorization: Bearer abc\" x", "curl -H\"Authorization: Bearer ***\" x"),
        ("curl --header='X-Api-Key: abc' x", "curl --header='X-Api-Key: ***' x"),
        ("curl -H 'Cookie: sid=abc; theme=dark' x", "curl -H 'Cookie: ***' x"),
        // options that take a password
        ("curl -uuser:pw x", "curl -u*** x"),
        ("curl --user=user:pw x", "curl --user=*** x"),
        ("curl -U user:pw x", "curl -U *** x"),
        ("mysql -uroot -ppass db", "mysql -uroot -p*** db"),
        ("sshpass -p pw ssh -p 22 root@host", "sshpass -p *** ssh -p 22 root@host"),
        ("docker login -u me -p pw", "docker login -u me -p ***"),
        ("/usr/local/bin/redis-cli -a pw ping", "/usr/local/bin/redis-cli -a *** ping"),
        // a login without a scheme before it, as proxies are written
        ("через прокси me:pw@10.0.0.1:8080 быстрее", "через прокси ***@10.0.0.1:8080 быстрее"),
        // tokens by their looks
        ("ASIAIOSFODNN7EXAMPLE", "ASIA***"),
        ("бот 8123456789:AAF-abcdefghijklmnopqrstuvwxyz01234 молчит", "бот 8123456789:*** молчит"),
        ("eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl", "eyJ***"),
        ("deploy with 9fK2xQ7mZp4Rt8Wv3Ls6Hd1N now", "deploy with *** now"),
        // what people write in a sentence
        ("my password is hunter2 fix the login", "my password is *** fix the login"),
        ("зайди на root@10.0.0.1 пароль Qwerty123 и почини", "зайди на root@10.0.0.1 пароль *** и почини"),
        ("пароль: 12345678 от вайфая", "пароль: *** от вайфая"),
        ("password = 'hunter2 two' ok", "password = *** ok"),
        ("the api key is 3f2a9c77b1d04e5f8a6b now", "the api key is *** now"),
        ("token: abc123", "token: ***"),
        // said to be the value: a "/" does not make it a path, and in quotes a plain word will do
        ("Secret access key: wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", "Secret access key: ***"),
        ("aws_secret_access_key = wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY", "aws_secret_access_key = ***"),
        ("username/password: admin/hunter2, fix the login page", "username/password: *** fix the login page"),
        ("password: P@ss/w0rd1 does not work", "password: *** does not work"),
        ("пароль это P@ss/w0rd1 и он не подходит", "пароль это *** и он не подходит"),
        ("DB_PASSWORD = \"supersecret\" does not work", "DB_PASSWORD = *** does not work"),
        ("api_key = \"abcdef123456\" gives 401", "api_key = *** gives 401"),
        ("SECRET_KEY = 'django-insecure-abcdef'", "SECRET_KEY = ***"),
        ("password: \"my dog ate it\" is refused", "password: *** is refused"),
        ("my password is 'sunshine' and it fails", "my password is *** and it fails"),
        ("token := \"supersecret\" in main.go", "token := *** in main.go"),
        ("log in with password:Qw/12345 please", "log in with password:*** please"),
        ("AWS_SECRET_ACCESS_KEY:wJa7rX4/K7MD3NG/bPxRf1 is refused", "AWS_SECRET_ACCESS_KEY:*** is refused"),
        ("'secret' => 'supersecret', 'port' => 3306", "'secret' => ***, 'port' => 3306"),
        // a shell takes what is glued to a quoted name for one word with it
        ("echo 'TOKEN='abc123 >> .env", "echo 'TOKEN='*** >> .env"),
        ("echo \"API_KEY=\"abc123 > .env", "echo \"API_KEY=\"*** > .env"),
        ("echo 'TOKEN='\"a b\" > .env", "echo 'TOKEN='*** > .env"),
        ("curl -H 'X-Api-Key:'abc123 x", "curl -H 'X-Api-Key:'*** x"),
    ])
    func redactsWhatPeopleReallyType(_ input: String, _ expected: String) {
        #expect(HookText.redact(input) == expected)
    }

    /// Tokens known by how they begin. Made up, and in two pieces: GitHub refuses a push that has them whole.
    @Test(arguments: [("sk_", "live_51HabcdefghijklmnopqrstuvWX", "sk_live_***"), ("hf_", "abcdefghijklmnopqrstuvwxyzABCDEFGH", "hf_***"),
                      ("glpat-", "abcDEF123456xyz78900", "glpat-***")])
    func redactsTokensByTheirBeginning(_ beginning: String, _ rest: String, _ expected: String) {
        #expect(HookText.redact("use \(beginning)\(rest) now") == "use \(expected) now")
    }

    /// A line that says nothing any more is no use either.
    @Test(arguments: [
        "grep \"token=\" app.log", "docker run -p 8080:80 app", "npm run auth:dev", "git clone git@github.com:o/r.git", "open https://auth.example.com:8443/x",
        "curl keycloak:8080/health", "git cherry-pick 4f1c9e2a7b3d8056e1fa2c94b7d03e6a5c8f1b20", "resume 550e8400-e29b-41d4-a716-446655440000",
        "MyComponentV2TestHelperFactory.swift", "test_handles_2_very_long_names_and_3_more.py", "claude-opus-5-6-20261224", "index-DxK3b2Qa.js",
        "fix Auth::Login2 crash", "make tests pass 100%", "max tokens: 4096", "reset password flow for 2 admins", "fix the password-reset page",
        "rename key UserDefaultsStoreV2", "password https://example.com/reset1", "ключевой момент: 12 файлов", "add 2 keys: F13 and F14",
        "fix KeyError: 'user_id' in parse.py", "ssh key: ~/.ssh/id_ed25519 is refused", "private_key = \"~/.ssh/id_ed25519\" is refused",
        "git show auth:src/auth/v2/login.ts", "git show key:Sources/MD5/SHA256/RC4.swift", "curl token-service:8080/v1/health", "echo PWD:~/work/app2",
        "the key is \"title\" now", "grep -rn 'password' 'src/auth2'", "password: \"\" is let in",
        "rg '\"token=\"' src --glob '*.py *.js'", "why does `grep \"token=\"` find nothing", "print(\"password: \", x); print(\"done\")",
    ])
    func whatIsNoSecretStays(_ text: String) {
        #expect(HookText.redact(text) == text)
    }

    /// Whatever ordinary text stands around it, a secret with its name on it never shows.
    @Test func noContextUncoversASecret() {
        let secret = "hunter2hunter2"
        let forms = ["token=\(secret)", "TOKEN='\(secret)'", "--token \(secret)", "--password=\(secret)", "\"password\":\"\(secret)\"", "\"password\": \"\(secret)\"",
                     "-H \"Authorization: Bearer \(secret)\"", "-H 'X-Api-Key: \(secret)'", "https://me:\(secret)@example.com/x", "https://example.com/x?a=1&key=\(secret)",
                     "-u me:\(secret)", "sshpass -p \(secret)", "mysql -p\(secret)", "password is \(secret)", "пароль: \(secret)", "X-Api-Key:\(secret)",
                     "password: ab/\(secret)", "password:ab/\(secret)", "api_key = '\(secret)'", "'TOKEN='\(secret)"]
        let around = ["echo", "&&", "|", "\"", "'", "\"a", "b'", "don't", "a=b", "x=\"y", "{", "},", "***", "\\", "--flag", "привет", "https://example.com/z?a=1", "n:1", "1.2.3.4:80", "…"]
        var random = HookTestRandom(seed: 11)
        func some() -> [String] { (0..<Int.random(in: 0...4, using: &random)).map { _ in around.randomElement(using: &random)! } }
        for _ in 0..<4_000 {
            let text = (some() + [forms.randomElement(using: &random)!] + some() + [forms.randomElement(using: &random)!] + some()).joined(separator: " ")
            let shown = HookText.redact(text)
            #expect(!shown.contains("hunter2"), "\(text) -> \(shown)")
        }
    }

    /// Anything at all goes in, and something comes out.
    @Test func anythingGoesIn() {
        let parts = ["key", "=", ":", "\"", "'", " ", "-H", "--header=", "-u", "-p", "mysql", "Bearer", "Authorization", "***", "\\", ",", "{", "пароль", "://", "@", "a1B2", "is", "\u{301}", "👩‍👩‍👧‍👦"]
        var random = HookTestRandom(seed: 12)
        for _ in 0..<6_000 {
            _ = HookText.redact((0..<Int.random(in: 0...12, using: &random)).map { _ in parts.randomElement(using: &random)! }.joined())
        }
        let started = threadSeconds()
        for part in parts { _ = HookText.redact(String(repeating: part, count: 20_000)) }
        for pair in ["key=\"", "\"key\":\"x\",", "key:x ", "-H\"key:", "key: ", ",a:b", "a:b@c ", "\"key=\",", "\"key=\"\"\"", "key = \""] { _ = HookText.redact(String(repeating: pair, count: 20_000)) }
        _ = HookText.redact("key " + String(repeating: "= ", count: 100_000) + "x")
        #expect(threadSeconds() - started < 60, "something here is no longer linear")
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
        #expect(HookText.clip("👩‍👩‍👧‍👦 abcdefghijk", to: 10) == "👩‍👩‍👧‍👦 abcdefgh…")
        #expect(HookText.head("one two three", 9) == "one two")       // "thr" would be half a word
        #expect(HookText.head("onetwothree", 4) == "onet")
        #expect(HookText.head("short", 9) == "short")
    }

    /// One "character" may be a letter under a thousand accents: what is shown is bounded in bytes too.
    @Test func cutsByWeight() {
        let heavy = "e" + String(repeating: "\u{301}", count: 50), title = HookText.short(String(repeating: heavy + "x", count: 30))
        #expect(heavy.count == 1 && heavy.utf8.count == 101)
        #expect(title == heavy + "x" + heavy + "x")
        #expect(HookText.clip(String(repeating: heavy, count: 9), to: 28) == heavy + "…")
        #expect(HookText.short("e" + String(repeating: "\u{301}", count: 1_000)).isEmpty)
        #expect(ToolLine.line(tool: "Bash", input: ["command": .string(String(repeating: heavy, count: 30))]).utf8.count < 200)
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
        let started = threadSeconds()
        #expect(HookText.title(prompt: "<pasted_content id=\"7\">\n\(paste)</pasted_content id=\"7\">\nwhat went wrong here?") == "what went wrong here?")
        #expect(HookText.title(prompt: String(repeating: "<a>", count: 400_000) + " tail") == "tail")
        #expect(HookText.title(prompt: String(repeating: "<", count: 1_000_000)).count == 60)
        #expect(HookText.redact(String(repeating: "key", count: 300_000)).count == 900_000)
        #expect(HookText.redact(String(repeating: "a=", count: 300_000) + " token=x").hasSuffix("token=***"))
        #expect(threadSeconds() - started < 20, "something here is no longer linear")
    }
}
