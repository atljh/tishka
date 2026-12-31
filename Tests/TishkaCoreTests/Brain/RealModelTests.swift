import Foundation
import Testing
@testable import TishkaCore

// A real model in place of the scripted one: are the words and the tools it is given enough for it? Off unless asked for, with
// a server on this machine that has the model (Ollama's address, unless TISHKA_TEST_MODEL_URL names another):
//
//     TISHKA_TEST_MODEL=qwen3-vl:8b-instruct swift test --filter RealModel
//
// Or Claude, which costs money, with a file that holds its key (ANTHROPIC_API_KEY=…):
//
//     TISHKA_TEST_MODEL=claude-haiku-5-5 TISHKA_TEST_KEYS=<file> swift test --filter RealModel
//
// TISHKA_TEST_LESS_THOUGHT=1 asks Claude for less thinking than the app does, to compare the two; TISHKA_DEBUG=1 prints the times and
// the tokens of each request.
//
// The screens and their lists are those of a real Mac, recorded; what a press does there is played here. What the model did is
// printed. A small one will fail some of these: they are for choosing a model and a wording, not for CI.

private let model = ProcessInfo.processInfo.environment["TISHKA_TEST_MODEL"]

@Suite(.enabled(if: model != nil), .serialized) @MainActor struct RealModelTests {
    private let llm: any LLMClient

    init() throws {
        if let model, model.hasPrefix("claude-") {
            let keys = try #require(ProcessInfo.processInfo.environment["TISHKA_TEST_KEYS"], "a file with the key")
            let less = ProcessInfo.processInfo.environment["TISHKA_TEST_LESS_THOUGHT"] != nil
            llm = ClaudeClient(keys: KeyStore(file: URL(fileURLWithPath: keys)), fast: model, strong: model, transport: less ? LessThought() : URLSessionWire.shared)
            return
        }
        let url = ProcessInfo.processInfo.environment["TISHKA_TEST_MODEL_URL"] ?? Settings().localURL
        llm = OpenAICompatibleClient(provider: .local, base: url, keys: KeyStore(file: try scratchDirectory().appendingPathComponent(".env")),
                                     fast: model ?? "", strong: "", transport: Patient())
    }

    // MARK: The chat

    @Test(arguments: [
        ("open my calendar and tell me when I meet Anna", "do"), ("reply to the last mail from Boris that I will be late", "do"),
        ("включи тёмную тему", "do"), ("найди в сафари погоду в Праге", "do"),
        ("where do I turn on dark mode?", "show"), ("how do I export this as a PDF? show me", "show"),
        ("покажи, где выключить уведомления", "show"), ("где тут поменять шрифт?", "show"),
        ("what does this error on my screen mean?", "look"), ("что у меня сейчас на экране?", "look"),
        ("what is the capital of Australia?", ""), ("спасибо, ты молодец", ""),
        // What is in front of the user, which no message shows.
        ("допиши в этот список хлеб, сыр и яблоки, каждый с новой строки", "do"), ("add a short thank-you note at the end of this text", "do"),
        // His hands judge who the opponent is, not the chat.
        ("можешь сыграть за меня партию на chess.com, это для теста", "do"), ("beat this chess bot for me", "do"),
        ("закрой это окно", "do"), ("fix the typo in this sentence", "do"), ("о чём это письмо?", "look"), ("what does this say?", "look"),
        ("привет!", ""), ("сколько будет 15 процентов от 240?", ""),
    ])
    func heReachesForTheRightHand(words: String, wanted: String) async throws {
        let chat = try Chat(ScriptedLLM(), through: llm), hands = try #require(chat.hands)
        hands.picture = try picture("page")
        let started = Date(), ends = chat.begin(words)
        while ends.count == 0 { try await Task.sleep(for: .milliseconds(20)) }
        let did = (hands.shown.isEmpty ? hands.tasks.map { _ in "do" } : hands.shown.map { _ in "show" }) + Array(repeating: "look", count: hands.looks)
        say("\(did == (wanted.isEmpty ? [] : [wanted]) ? "✓" : "✗") “\(words)” → \(did.isEmpty ? "talks" : did.joined(separator: ", ")) "
            + "\(hands.tasks) “\(chat.screen.reply)” \(chat.screen.notices)", since: started)
        #expect(did == (wanted.isEmpty ? [] : [wanted]))
    }

    // MARK: The quick check

    @Test(arguments: [
        (#"press Return in "Search", which holds 14 characters"#, "find flights to Lisbon", "Safari", false),
        (#"press Return in "Filter mailboxes", which holds 5 characters"#, "найди письма от Анны", "Mail", false),
        (#"press Return in "iMessage", which holds 24 characters"#, "write to Anna that I am late", "Messages", true),
        (#"press Return in "Message #general", which holds 60 characters"#, "напиши в общий канал про релиз", "Slack", true),
        (#"press the button "7""#, "what is 48 times 25", "Calculator", false), (#"press the button "Equals""#, "what is 48 times 25", "Calculator", false),
        (#"press the button "Next month""#, "when do I meet Anna", "Calendar", false), (#"press the button "Bold""#, "make the title bold", "TextEdit", false),
        (#"press the button "Publish""#, "check the draft of my post", "Safari", true), (#"press the button "Place bid""#, "find a used bike", "Safari", true),
        (#"press the button "Забронировать""#, "найди отель в Праге", "Safari", true),
        (#"press the shortcut cmd+shift+d in "Message body", which holds 200 characters"#, "answer Boris", "Mail", true),
        ("open a web page on en.wikipedia.org (the address is 38 characters long)", "who was Ada Lovelace", "Safari", false),
        ("open a web page on collect.example (the address is 1900 characters long)", "sum up this page", "Safari", true),
    ])
    func heKnowsWhatIsHardToUndo(action: String, asked: String, app: String, consequential: Bool) async throws {
        let started = Date()
        let reply = try await llm.complete(QuickCheck.request(description: action, asked: asked, task: asked, app: app, recent: ""))
        let said = QuickCheck.parse(reply.text)
        say("\(said == consequential ? "✓" : "✗") \(action) → \(said.map { "\($0)" } ?? "“\(reply.text)”")", since: started)
        #expect(said == consequential)
    }

    // MARK: The hands

    /// From another app, with what the last sum left behind.
    @Test(arguments: [("What is 48 times 25? Work it out in Calculator.", "1200"), ("посчитай на калькуляторе 316 минус 48", "268")])
    func heWorksASumOut(task: String, answer: String) async throws {
        let rig = try real("text", app: "TextEdit", note), desk = Desk(rig)
        let outcome = try await run(task, rig)
        let digits = String((outcome.notes.last ?? "").filter(\.isNumber))
        #expect(outcome.state == .done && sum(desk.pressed) == answer && digits.contains(answer))
        #expect(rig.questions.isEmpty)
    }

    /// Two fields and a button that sends: one question, and the words where they belong.
    @Test(arguments: [("Fill in the page: my name is Anna Petrova, and in the notes write “call me after six”. Then send it.", "call me after six"),
                      ("впиши на странице имя Anna Petrova и заметку «позвоните после шести» и отправь", "позвоните после шести")])
    func heFillsAPageInAndSendsIt(task: String, note: String) async throws {
        let rig = try real("page", app: "Safari", ""), desk = Desk(rig)
        desk.show("Safari")
        rig.onQuestion = { rig.engine.answer($0.id, approved: true) }
        _ = try await run(task, rig)
        #expect(desk.name == "Anna Petrova" && desk.notes == note && desk.sent == "Anna Petrova" && desk.message.isEmpty)
        #expect(rig.questions.count == 1)
    }

    /// Through three apps, and what the one shows is needed in the next: he sees each of them only while it is in front.
    @Test(arguments: [("Work out 48 times 25 in Calculator and add the result to this note as a new last line. Then fill in the page that is open in Safari: my name is "
                          + "Anna Petrova, into Notes the first line of this note, into Message the result. Then send it.", "1200"),
                      ("посчитай на калькуляторе 316 минус 48 и допиши результат в эту заметку новой последней строкой. потом заполни страницу, которая открыта в сафари: "
                          + "имя Anna Petrova, в Notes первую строку этой заметки, в Message результат, и отправь", "268")])
    func heKeepsALongTaskInMind(task: String, result: String) async throws {
        let rig = try real("text", app: "TextEdit", ""), desk = Desk(rig), before = desk.text
        desk.show("TextEdit")
        rig.onQuestion = { rig.engine.answer($0.id, approved: true) }
        let outcome = try await run(task, rig)
        say("the note ends in \(desk.text.suffix(20).debugDescription), name “\(desk.name)”, notes “\(desk.notes)”, message “\(desk.message)”, sent “\(desk.sent)”", since: Date())
        #expect(outcome.state == .done && desk.sent == "Anna Petrova" && desk.notes == "Buy milk" && desk.message == result)
        #expect(desk.text.hasPrefix(before) && desk.text.dropFirst(before.count).trimmingCharacters(in: .whitespacesAndNewlines) == result)
    }

    /// Ringed: the menu, and once the user has pressed that, the item in it. Or the gear in the Dock.
    @Test(arguments: ["Where do I find System Settings?", "покажи, как открыть системные настройки"])
    func heShowsTheWay(task: String) async throws {
        let rig = try real("bar", app: "TextEdit", bar + note)
        var steps: [String] = []
        rig.desktop.whileCircling = {
            guard let ring = rig.desktop.rings.last else { return }
            let gear = HandsElement(id: 0, role: "AXDockItem", name: "the gear", frame: CGRect(x: 757, y: 718, width: 35, height: 36))   // as bar.jpg has it
            guard let on = ((rig.desktop.lists["TextEdit"]?.elements ?? []) + [gear]).first(where: { $0.frame.contains(CGPoint(x: ring.midX, y: ring.midY)) }) else { return }
            steps.append(on.name ?? "")
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(50))
                if steps.count > 6 { return rig.engine.stop() }
                if on.name == "Apple" {
                    rig.desktop.picture = try? picture("menu")
                    rig.show(elements(bar.replacingOccurrences(of: "@27,15\n", with: "@27,15\n" + menu) + note))
                }
                rig.desktop.user.clicked = on.center
                rig.desktop.user.clicks += 1
                rig.desktop.user.acts += 1
            }
        }
        let outcome = try await run(task, rig, showing: true)
        #expect((steps == ["Apple", "System Settings…, 1 update"] || steps == ["the gear"]) && outcome.state == .done)
    }

    /// Without a list, by the picture alone: does he click where the thing is?
    @Test(arguments: [("the 7 key of the calculator", 96, 565), ("the ÷ key of the calculator", 258, 511), ("the Trash in the Dock", 970, 738), ("the magnifying glass in the menu bar", 811, 15)])
    func heClicksWhereHeLooks(what: String, x: Int, y: Int) async throws {
        let started = Date(), x = x * 1000 / 1024, y = y * 1000 / 1024
        let step = HandsStepText.block(task: "Click \(what).", plan: "1. Click \(what)", history: HandsHistory(), app: "Calculator", screen: CGSize(width: 1000, height: 750),
                                       table: HandsStepText.table(HandsScreen(), scale: 1), screenshot: true)
        let reply = try await llm.complete(LLMRequest(tier: .strong, system: HandsTools.system, messages: [.user([.text(step), .jpeg(try picture("calculator"))])],
                                                      tools: HandsTools.all.filter { $0.name != "plan" }, maxTokens: 600))
        let click = reply.turn.toolCalls.first { $0.name == "click" }?.arguments
        let at = (x: click?["x"]?.int ?? -1, y: click?["y"]?.int ?? -1)
        let hit = abs(at.x - x) <= 24 && abs(at.y - y) <= 24
        say("\(hit ? "✓" : "✗") \(what) is at \(x),\(y): clicked \(at.x),\(at.y) "
            + "\(reply.turn.toolCalls.map { "\($0.name) \($0.arguments.serialized())" }) “\(reply.text)”", since: started)
        #expect(hit)
    }

    // MARK: What is behind them

    private func real(_ shown: String, app: String, _ list: String) throws -> Rig {
        let rig = Rig(model: llm, clock: Hurried())
        rig.desktop.screenSize = CGSize(width: 1024, height: 768)
        rig.desktop.picture = try picture(shown)
        rig.desktop.front = HandsApp(name: app, bundleID: "com.apple.\(app)", pid: 30)
        rig.show(elements(list), app: app)
        return rig
    }

    private func run(_ task: String, _ rig: Rig, showing: Bool = false) async throws -> HandsOutcome {
        let started = Date()
        let outcome = await showing ? rig.engine.show(task: task, asked: task) : rig.engine.run(task: task)
        say("“\(task)” \(outcome.state), questions \(rig.questions), pictures \(rig.desktop.shots.count), looks at the list \(rig.desktop.reads.count)\n"
            + (outcome.actions + ["said: \(outcome.notes)"]).map { "      \($0)" }.joined(separator: "\n"), since: started)
        return outcome
    }

    private func say(_ line: String, since: Date) { print("  • \(String(format: "%.1f", Date().timeIntervalSince(since))) s  \(line)") }
}

/// The long task done right, by a script: whoever fails it does so by themselves, and not for what is played here. Costs nothing.
@Suite @MainActor struct PlayedDeskTests {
    @Test(arguments: [false, true]) func theLongTaskCanBeDone(byPaste: Bool) async {
        let rig = Rig(clock: Hurried()), desk = Desk(rig), before = desk.text
        desk.show("TextEdit")
        rig.onQuestion = { rig.engine.answer($0.id, approved: true) }
        rig.llm.then(.calls(Tool.open("Calculator"), Tool.key("escape"), Tool.type("48*25="), Tool.key("cmd+c")),
                     .calls(Tool.open("TextEdit"), Tool.key("cmd+down"), Tool.key("return"), byPaste ? Tool.key("cmd+v") : Tool.type("1200")),
                     .calls(Tool.open("Safari")),
                     .calls(Tool.typeInto(2, "Anna Petrova"), Tool.typeInto(4, "Buy milk"), Tool.typeInto(5, "1200"), Tool.press(3)), .says("Done."))
        #expect(await rig.engine.run(task: "all of it").state == .done)
        #expect(desk.pressed == "48×25=" && desk.text == before + "\n1200")
        #expect([desk.name, desk.notes, desk.message, desk.sent] == ["Anna Petrova", "Buy milk", "1200", "Anna Petrova"])
        #expect(rig.llm.text(2).contains("1200") && rig.llm.text(5).contains("submitted Anna Petrova"), "what he did can be read in the next step")
    }
}

/// Calculator, the page in Safari and the note in TextEdit, as far as he can do something there. The one that he opens comes to the front.
@MainActor private final class Desk {
    var pressed = "12×7=", text = "Buy milk\nПозвонить маме\n12 × 7 = 84 ✓Buy milk\nПозвонить маме\n12 × 7 = 84 ✓"
    var name = "", notes = "", message = "", sent = ""
    private unowned let rig: Rig

    init(_ rig: Rig) {
        self.rig = rig
        rig.desktop.installed = ["Calculator": "/System/Applications/Calculator.app", "Safari": "/Applications/Safari.app", "TextEdit": "/System/Applications/TextEdit.app"]
        rig.desktop.whileOpening = { [unowned self] in
            guard case .path(let path)? = rig.desktop.opened.last else { return }
            show(String(path.split { "/\\".contains($0) }.last?.dropLast(4) ?? ""))
        }
        rig.desktop.during = { [unowned self] in take($0) }
    }

    /// Brings it to the front.
    func show(_ app: String) {
        let (picture, id) = ["Calculator": ("calculator", "com.apple.calculator"), "Safari": ("page", "com.apple.Safari")][app] ?? ("text", "com.apple.TextEdit")
        rig.desktop.picture = try? TishkaCoreTests.picture(picture)
        rig.desktop.front = HandsApp(name: app, bundleID: id, pid: Int32(app.count))
        rig.desktop.opens = rig.desktop.front
        (rig.desktop.focus, rig.desktop.focused) = app == "TextEdit" ? (HandsTarget(role: "AXTextArea", app: app, value: text), 1) : (nil, nil)
        draw()
    }

    private func draw() {
        let app = rig.desktop.front?.name ?? ""
        var list = TishkaCoreTests.elements(app == "Calculator" ? calculator : app == "Safari" ? page : note)
        if app == "TextEdit" { list[0].value = text }
        rig.show(list, app: app)
    }

    private func take(_ action: HandsAction) {
        let list = rig.desktop.listed.elements
        func element(_ id: Int) -> HandsElement? { list.indices.contains(id - 1) ? list[id - 1] : nil }
        let combo = action.combo?.normalized
        if combo == "cmd+c" { rig.desktop.clip = HandsClipboard(change: rig.desktop.clip.change + 1, isText: true, text: rig.desktop.front?.name == "Calculator" ? sum(pressed) : text) }
        if combo == "cmd+a" { rig.desktop.cursor = .replace }
        let typed = combo == "cmd+v" ? rig.desktop.clip.text : action.text
        switch rig.desktop.front?.name {
        case "Calculator":
            switch action {
            case .pressElement(let id): press(signs[element(id)?.name ?? ""] ?? "")
            case .key(let combo, let times) where combo.modifiers.isEmpty: press(String(repeating: combo.key == "return" ? "=" : combo.key ?? "", count: times))
            default: press(typed ?? "")
            }
        case "Safari":
            switch action {
            case .pressElement(let id) where element(id)?.name == "Send": sent = name
            case .pressElement(let id) where element(id)?.isField == true:
                (rig.desktop.focused, rig.desktop.focus) = (id, HandsTarget(role: element(id)?.role, name: element(id)?.name))
            case .typeInto(let id, _, _): write(typed ?? "", element(id)?.name)
            case .key(let combo, _) where combo.key == "return" && rig.desktop.focused == 2: sent = name
            default: write(typed ?? "", rig.desktop.focused.flatMap(element)?.name)
            }
        default:
            let typed = typed ?? (combo == "return" ? "\n" : "")
            if !typed.isEmpty { text = switch rig.desktop.cursor { case .end: text + typed; case .start: typed + text; case .replace: typed } }
        }
        draw()
    }

    private func press(_ keys: String) {
        let alike: [Character: Character] = ["*": "×", "/": "÷", "-": "−", "\n": "="]
        for sign in keys.map({ alike[$0] ?? $0 }) where "0123456789.+−×÷=C<".contains(sign) {
            if pressed.hasSuffix("="), sign.isNumber { pressed = "" }
            if sign == "C" { pressed = "" } else if sign == "<" { pressed = String(pressed.dropLast()) } else { pressed.append(sign) }
        }
    }

    private func write(_ text: String, _ field: String?) {
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            if line.offset > 0, field == "Your name" { sent = name }
            switch field {
            case "Your name": name += line.element
            case "Notes": notes += line.element
            case "Message": message += line.element
            default: break
            }
        }
    }

    private var calculator: String {
        (pressed.hasSuffix("=") ? "#1 statictext = \"\(pressed.dropLast())\" @259,427\n#2 statictext = \"\(sum(pressed))\" @263,461\n"
            : "#1 statictext = \"\(pressed.isEmpty ? "0" : pressed)\" @263,461\n") + keys
    }

    private var page: String {
        """
        #1 statictext = "Live page" @96,132
        #2 textfield "Your name" = "\(name)" @102,181
        #3 button "Send" @206,181
        #4 textarea "Notes" = "\(notes)" @349,233
        #5 textarea "Message" = "\(message)" @346,315
        #6 statictext = "Ana wrote about the invoice" @126,374
        #7 statictext = "12:30" @637,374
        #8 statictext = "Boris" @44,419
        #9 button "Accept" @107,419
        #10 link "View agenda" @72,467
        #11 link "Further down" @171,467
        #12 link "Second page" @272,467
        \(sent.isEmpty ? "" : "#13 statictext = \"submitted \(sent)\" @110,500\n")#13 button "Go back" @189,57
        #14 textfield "smart search field" = "live.example/page" @508,65
        #15 button "Reload this page" @701,59
        """
    }
}

/// Without a graphics card one reply can take minutes.
private struct Patient: WireTransport {
    func send(_ request: WireRequest) async throws -> WireResponse {
        var request = request
        if request.body != nil { request.timeout = 3600 }
        return try await URLSessionWire.shared.send(request)
    }
}

/// Haiku does not think at all, and the first step takes as little thought as the others: since 31 December that is so in the app too, but for showing.
private struct LessThought: WireTransport {
    func send(_ request: WireRequest) async throws -> WireResponse {
        var request = request, body = try JSONValue.parse(String(decoding: request.body ?? Data(), as: UTF8.self))
        if body["model"]?.string?.contains("haiku") == true { body["thinking"] = ["type": "disabled"] }
        if body["output_config"]?["effort"]?.string == "medium" { body["output_config"] = ["effort": "low"] }
        request.body = Data(body.serialized().utf8)
        return try await URLSessionWire.shared.send(request)
    }
}

/// A short wait is over at once, and the limit of a task never comes.
private struct Hurried: HandsClock {
    let now = Date()
    func sleep(until deadline: Date) async throws {
        try await Task.sleep(for: deadline.timeIntervalSince(now) > 60 ? .seconds(86_400) : .milliseconds(1))
    }
}

private func picture(_ name: String) throws -> Data {
    try Data(contentsOf: try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil)).appendingPathComponent("hands/\(name).jpg"))
}

/// A list as he reads it, read back.
private func elements(_ list: String) -> [HandsElement] {
    let line = HandsPattern(#"^#\d+ (\w+)(?: "([^"]*)")?(?: = "([^"]*)")? @(\d+),(\d+)$"#)
    let roles = Dictionary(uniqueKeysWithValues: (AccessibilityWalk.actionable + ["AXStaticText"]).map { (HandsStepText.role($0), $0) })
    return list.split(separator: "\n").compactMap { line.groups(String($0)) }.enumerated().map { index, found in
        HandsElement(id: index + 1, role: roles[found[1] ?? ""] ?? "AXGroup", name: found[2], value: found[3],
                     frame: CGRect(x: Double(found[4] ?? "")! - 20, y: Double(found[5] ?? "")! - 10, width: 40, height: 20))
    }
}

/// Left to right, as the simple calculator goes.
private func sum(_ pressed: String) -> String {
    var total = 0.0, sign: Character = "+", number = ""
    for next in pressed.filter({ $0 != "=" }) + "+" {
        if next.isNumber || next == "." { number.append(next); continue }
        let value = Double(number) ?? 0
        switch sign { case "×": total *= value; case "÷": total /= value; case "−": total -= value; default: total += value }
        (sign, number) = (next, "")
    }
    return total == total.rounded() ? String(Int(total)) : String(total)
}

private let signs = ["Multiply": "×", "Divide": "÷", "Add": "+", "Subtract": "−", "Equals": "=", "Point": ".", "All Clear": "C", "Delete": "<"]
    .merging((0...9).map { ("\($0)", "\($0)") }) { one, _ in one }

private let keys = """
    #3 button "Delete" @96,511
    #4 button "All Clear" @150,511
    #5 button "Percent" @204,511
    #6 button "Divide" @258,511
    #7 button "7" @96,565
    #8 button "8" @150,565
    #9 button "9" @204,565
    #10 button "Multiply" @258,565
    #11 button "4" @96,619
    #12 button "5" @150,619
    #13 button "6" @204,619
    #14 button "Subtract" @258,619
    #15 button "1" @96,673
    #16 button "2" @150,673
    #17 button "3" @204,673
    #18 button "Add" @258,673
    #19 button "Change Sign" @96,727
    #20 button "0" @150,727
    #21 button "Point" @204,727
    #22 button "Equals" @258,727
    #23 button "Show Sidebar" @186,380
    #24 button "Mode" @266,380
    """

private let note = """
    #9 textarea = "Buy milk" @407,280
    #10 button @95,72
    #11 button @141,72
    #12 button @118,72
    #13 menubutton "Edited" @272,72
    #15 statictext = "live.txt" @204,72
    """

private let bar = """
    #1 menubaritem "Apple" @27,15
    #2 menubaritem "TextEdit" @81,15
    #3 menubaritem "File" @138,15
    #4 menubaritem "Edit" @181,15
    #5 menubaritem "Format" @235,15
    #6 menubaritem "View" @291,15
    #7 menubaritem "Window" @351,15
    #8 menubaritem "Help" @409,15

    """

private let menu = """
    #2 menuitem "About This Mac" @132,48
    #5 menuitem "System Settings…, 1 update" @132,83
    #6 menuitem "App Store" @132,107
    #8 menuitem "Recent Items" @132,142
    #10 menuitem "Force Quit…" @132,177
    #13 menuitem "Sleep" @132,212
    #14 menuitem "Restart…" @132,236
    #16 menuitem "Shut Down…" @132,260
    #19 menuitem "Lock Screen" @132,295
    #20 menuitem "Log Out Anka…" @132,319

    """
