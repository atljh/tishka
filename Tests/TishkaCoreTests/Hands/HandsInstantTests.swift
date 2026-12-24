import Foundation
import Testing
@testable import TishkaCore

/// Commands carried out at once: no model is ever asked.
@MainActor @Suite struct HandsInstantTests {
    let rig = Rig()

    // MARK: - Open and quit

    @Test func openingAnAppNeedsNoPermissionNoModelAndNoDrop() async {
        rig.desktop.granted = SetupState(accessibility: false, screen: false)
        rig.desktop.opens = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)
        #expect(await rig.engine.instant("Open Safari.") == "Opened Safari.")
        #expect(rig.desktop.opened == [.path("/Applications/Test Safari.app")])
        #expect(rig.desktop.requested.isEmpty && rig.desktop.began == 0 && rig.llm.requests.isEmpty)
        #expect(rig.works == [WorkStatus(doing: "Getting ready", task: "Open Safari.", step: 0), nil])
        #expect(rig.events == [IslandEvent(session: SessionID.hands, mood: .done, text: "Opened Safari.", icon: .bolt, project: "Safari")])
    }

    @Test func linksAndFoldersOpenAsTheyAre() async {
        #expect(await rig.engine.instant("open https://example.com/a?b=c") == "Opened https://example.com/a?b=c.")
        #expect(await rig.engine.instant("open the Downloads folder") == "Opened Downloads.")
        #expect(await rig.engine.instant("open www.apple.com") == "Opened www.apple.com.")
        #expect(rig.desktop.opened == [.url("https://example.com/a?b=c"), .path("/Users/me/Downloads"), .url("https://www.apple.com")])
        #expect(rig.questions.isEmpty)
    }

    @Test func openingAProgramAsksExactlyAsTheModelsOpenWould() async {
        #expect(await rig.engine.instant("open /nowhere/x.command") == "I didn't open /nowhere/x.command.")
        #expect(rig.questions == ["Open /nowhere/x.command? It can run or install something."])
        #expect(rig.desktop.opened.isEmpty)
        #expect(rig.last?.interrupted == true && rig.last?.mood == nil, "a no is the user's own doing, not a failure")

        rig.answers = [true]
        #expect(await rig.engine.instant("open /nowhere/x.command") == "Opened /nowhere/x.command.")
        #expect(rig.desktop.opened == [.path("/nowhere/x.command")], "the place that was judged is the place that is opened")
    }

    @Test func anAppOutsideTheApplicationsFoldersAsks() async {
        rig.desktop.installed["Xyzzy"] = "/nowhere/Xyzzy.app"
        #expect(await rig.engine.instant("open Xyzzy") == "I didn't open Xyzzy.")
        #expect(rig.questions == ["Open /nowhere/Xyzzy.app? It can run or install something."])
    }

    @Test func whatNamesNothingIsLeftToAModel() async {
        for phrase in ["open Xyzzy", "open a new tab", "start a timer for 5 minutes", "quit the browser", "press ok", "press send"] {
            #expect(await rig.engine.instant(phrase) == nil, "\(phrase)")
        }
        #expect(rig.events.isEmpty && rig.works.isEmpty, "nothing flickers on the island for a sentence that was not a command")

        // The same words as a task go to the model, which may know what was meant.
        rig.llm.then(.says("There is no app called Xyzzy."))
        #expect(await rig.engine.run(task: "open Xyzzy").state == .done)
        #expect(rig.llm.requests.count == 1)
    }

    @Test func quittingFindsTheAppPeopleMeanAndNeverLaunchesOne() async {
        rig.desktop.running = [HandsApp(name: "Google Chrome", bundleID: "com.google.Chrome", pid: 3), HandsApp(name: "Chrome Remote Desktop", pid: 4)]
        #expect(await rig.engine.instant("quit chrome") == "Quit Google Chrome.")
        #expect(rig.desktop.quitted == ["Google Chrome"])
        #expect(rig.last == IslandEvent(session: SessionID.hands, mood: .done, text: "Quit Google Chrome.", icon: .bolt))
        #expect(rig.questions.isEmpty, "the user's own words need no question")

        #expect(await rig.engine.instant("Close Notes.") == "Notes isn't open.")
        #expect(rig.desktop.opened.isEmpty && rig.desktop.quitted == ["Google Chrome"])
    }

    @Test func aTaskThatIsAnInstantCommandTakesTheShortWay() async {
        let outcome = await rig.engine.run(task: "open Safari")
        #expect(outcome == HandsOutcome(state: .done, actions: ["Opening Safari"], notes: ["Opened Safari."]))
        #expect(rig.llm.requests.isEmpty)
        #expect(rig.last?.meta == nil, "no steps were taken")
    }

    // MARK: - Scroll and keys

    @Test func scrollingHappensAtThePointerAndNeedsAccessibilityOnly() async {
        rig.desktop.granted = SetupState(accessibility: true, screen: false)
        #expect(await rig.engine.instant("scroll down") == "Done.")
        #expect(await rig.engine.instant("Scroll Up a little!") == "Done.")
        #expect(rig.desktop.inputs == [.scroll(at: CGPoint(x: 7, y: 9), direction: .down, amount: 6, modifiers: []),
                                       .scroll(at: CGPoint(x: 7, y: 9), direction: .up, amount: 2, modifiers: [])])
        #expect(rig.desktop.requested.isEmpty && rig.desktop.shots.isEmpty && rig.events.allSatisfy { $0.setup == nil })
    }

    @Test func withoutAccessibilityAScrollWaitsForThatOnePermission() async {
        rig.desktop.granted = SetupState(accessibility: false, screen: false)
        async let reply = rig.engine.instant("scroll down")
        await rig.eventually("the checklist is up") { rig.clock.waits.contains(1.5) }
        #expect(rig.desktop.requested == [SetupState(accessibility: false, screen: true)], "Screen Recording is not asked for")
        #expect(rig.events.last?.text == "I need one more permission to use your Mac")
        rig.desktop.granted.accessibility = true
        rig.clock.advance(by: 1.5)
        #expect(await reply == "Done.")
    }

    @Test func tabKeysGoStraightThrough() async {
        #expect(await rig.engine.instant("next tab") == "Done.")
        #expect(await rig.engine.instant("previous tab") == "Done.")
        #expect(await rig.engine.instant("press command+t") == "Done.")
        #expect(rig.desktop.inputs == [.key(KeyCombo(modifiers: .control, key: "tab"), repeats: 1),
                                       .key(KeyCombo(modifiers: [.control, .shift], key: "tab"), repeats: 1),
                                       .key(KeyCombo(modifiers: .command, key: "t"), repeats: 1)])
        #expect(rig.desktop.active?.name == "TextEdit", "the app in front gets the keys, not Tishka")
    }

    @Test func anInstantKeyPassesTheGateToo() async {
        #expect(await rig.engine.instant("press cmd+q") == "OK, I left it.")
        #expect(rig.questions == ["Press cmd+q? It quits the app."])
        #expect(rig.desktop.inputs.isEmpty && rig.last?.interrupted == true)

        rig.desktop.focus = terminal
        #expect(await rig.engine.instant("press return") == "OK, I left it.")
        #expect(rig.questions.last == "Press Return in Terminal? I can't tell what is on the line.")

        // Anywhere else Return could send something. No model is asked: he asks the user.
        rig.desktop.focus = HandsTarget(role: "AXTextArea", name: "Message", app: "Mail")
        rig.answers = [true]
        #expect(await rig.engine.instant("press return") == "Done.")
        #expect(rig.questions.last == "Press return in “Message”?")
        #expect(rig.llm.quickChecks.isEmpty && rig.llm.requests.isEmpty)

        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSearchField")
        #expect(await rig.engine.instant("press return") == "Done.")
        #expect(rig.questions.count == 3, "Return in a search field only finds things")
    }

    @Test func anInstantKeyIntoAPasswordFieldIsRefusedInWords() async {
        rig.desktop.focus = HandsTarget(role: "AXTextField", subrole: "AXSecureTextField")
        #expect(await rig.engine.instant("press a") == "That looks like a password or code field, so you need to type that yourself.")
        #expect(rig.desktop.inputs.isEmpty)
    }

    @Test func aFailedInstantCommandIsWordedForPeople() async {
        rig.desktop.refuse = { _ in "no key in the layout" }
        #expect(await rig.engine.instant("next tab") == "That didn't work.")
        #expect(rig.last?.mood == .failed && rig.last?.turnEnded == true && rig.last?.text == "That didn't work.")
    }

    // MARK: - Mac commands

    @Test func macCommandsComeFirst() async {
        rig.engine.musicControl = { $0 == "next" ? "Midnight City" : nil }
        #expect(await rig.engine.instant("next") == "Now: Midnight City.")
        #expect(await rig.engine.instant("next tab") == "Done.")
        #expect(rig.desktop.inputs.count == 1)
    }

    @Test func eachMacCommandDoesItsThingAndSaysSo() async {
        rig.mac.disks = 2
        let replies = ["sleep the display": "Display off.", "eject all disks": "Ejected 2 disks.", "dark mode": "Dark mode.",
                       "Turn off dark mode": "Light mode.", "toggle dark mode": "Switched.",
                       "hide desktop icons": "Desktop icons hidden. Say “show desktop icons” to bring them back.",
                       "show desktop icons": "Desktop icons are back."]
        for (said, reply) in replies { #expect(await rig.engine.instant(said) == reply) }
        #expect(Set(rig.mac.calls) == ["sleep", "eject", "dark true", "dark false", "dark toggle", "icons false", "icons true"])
        rig.mac.disks = 1
        #expect(await rig.engine.instant("eject everything") == "Ejected 1 disk.")
        rig.mac.disks = 0
        #expect(await rig.engine.instant("eject all") == "Nothing to eject.")
        #expect(rig.events.isEmpty, "the reply is the whole of it")
    }

    @Test func lockingNeedsAccessibility() async {
        #expect(await rig.engine.instant("Hey Tishka, lock the screen please.") == "Locked.")
        #expect(rig.mac.calls == ["lock"])
        rig.desktop.granted.accessibility = false
        #expect(await rig.engine.instant("lock my mac")?.hasPrefix("I need Accessibility permission to lock the screen") == true)
        #expect(rig.mac.calls == ["lock"] && rig.desktop.inputs.isEmpty)
    }

    @Test func textAndCodesOnScreenGoToTheClipboardOnly() async {
        rig.mac.text = ["Invoice 42", "Total 10 €", "Thanks"]
        #expect(await rig.engine.instant("copy the text on screen") == "Copied 3 lines from your screen.")
        #expect(rig.mac.copied == ["Invoice 42\nTotal 10 €\nThanks"])
        rig.mac.text = ["One"]
        #expect(await rig.engine.instant("grab all the text from my screen") == "Copied 1 line from your screen.")
        rig.mac.text = []
        #expect(await rig.engine.instant("copy text on screen") == "I couldn't find any text on your screen.")

        rig.mac.codes = ["https://example.com/secret-token", "second"]
        let reply = await rig.engine.instant("read the QR code on screen")
        #expect(reply == "Copied the first of 2 codes.", "what a code says never goes into a reply: a model may read it later")
        #expect(rig.mac.copied.last == "https://example.com/secret-token")
        rig.mac.codes = ["x"]
        #expect(await rig.engine.instant("scan the barcode") == "Copied the code.")
        rig.mac.codes = []
        #expect(await rig.engine.instant("scan qr") == "I don't see a QR code on your screen.")
    }

    @Test func emptyingTheTrashAsksFirst() async {
        #expect(await rig.engine.instant("empty the trash") == "Left the trash alone.")
        #expect(rig.questions == ["Empty the trash? This can’t be undone."])
        #expect(rig.mac.calls.isEmpty)
        #expect(rig.last == IslandEvent(session: SessionID.hands, text: "Left the trash alone.", interrupted: true), "the card does not linger")

        rig.answers = [true]
        #expect(await rig.engine.instant("Очисти корзину") == "Trash emptied.")
        #expect(rig.mac.calls == ["trash"])
        #expect(rig.events.suffix(2) == [IslandEvent(session: SessionID.hands, mood: .working, text: "Thanks, going ahead"),
                                         IslandEvent(session: SessionID.hands, mood: .done, text: "Trash emptied.", icon: .bolt)])
    }

    @Test func twoMinutesOfSilenceIsANo() async {
        rig.onQuestion = { _ in }
        async let reply = rig.engine.instant("empty my bin")
        await rig.eventually("asked") { rig.questions.count == 1 }
        #expect(rig.events.last?.confirm?.deadline == rig.clock.now.addingTimeInterval(120))
        rig.clock.advance(by: 120)
        #expect(await reply == "Left the trash alone.")
        #expect(rig.mac.calls.isEmpty)
    }

    @Test func stopAnswersAPendingMacQuestionWithNo() async {
        rig.onQuestion = { _ in }
        async let reply = rig.engine.instant("empty the trash")
        await rig.eventually("asked") { rig.questions.count == 1 }
        // One question at a time: neither a second one nor a task starts while it waits.
        rig.mac.listening = [[PortListener(pid: 71, name: "node", user: "me")]]
        #expect(await rig.engine.instant("kill port 3000") == "I'm still waiting for your answer to my last question.")
        #expect(await rig.engine.run(task: "do something").error == "I'm still waiting for your answer to my last question.")
        rig.engine.stop()
        #expect(await reply == "Left the trash alone.")
        #expect(rig.questions.count == 1)
    }

    @Test func aQuestionCanBeAnsweredOnlyOnce() async {
        var id = ""
        rig.onQuestion = { id = $0.id }
        async let reply = rig.engine.instant("empty the trash")
        await rig.eventually("asked") { !id.isEmpty }
        #expect(id.count == 8)
        #expect(!rig.engine.answer(confirm: "nope", approved: true), "an unknown id answers nothing")
        #expect(rig.engine.answer(confirm: id, approved: true))
        #expect(!rig.engine.answer(confirm: id, approved: false), "the second answer has expired")
        #expect(await reply == "Trash emptied.")
    }

    @Test func whoIsOnAPort() async {
        rig.mac.listening = [[PortListener(pid: 71, name: "node", user: "me"), PortListener(pid: 9, name: "nginx", user: "root")]]
        #expect(await rig.engine.instant("what's on port 3000?") == "node (pid 71) is on port 3000; nginx (pid 9) is on port 3000.")
        rig.mac.listening = []
        #expect(await rig.engine.instant("who's on port 8080") == "Nothing is listening on port 8080.")
        #expect(rig.mac.calls == ["port 3000", "port 8080"])
    }

    @Test func stoppingAPortTouchesOnlyTheUsersOwnProcessesAndNeverTishka() async {
        let node = PortListener(pid: 71, name: "node", user: "me")
        let mine = [node, PortListener(pid: 72, name: "node", user: "me"), PortListener(pid: 4242, name: "tishka", user: "me"),
                    PortListener(pid: 9, name: "nginx", user: "root")]
        // Asked about two of them; by the time the user answers one is gone, and its pid may be someone else's.
        rig.mac.listening = [mine, [node, PortListener(pid: 72, name: "postgres", user: "me")], []]
        rig.answers = [true]
        #expect(await rig.engine.instant("kill port 3000") == "Stopped node. Port 3000 is free.")
        #expect(rig.questions == ["Stop node on port 3000?"])
        #expect(rig.mac.stopped == [71])

        rig.mac.listening = [[node], [node], [node]]
        rig.answers = [true]
        #expect(await rig.engine.instant("free port 3000") == "I asked node to stop, but port 3000 is still taken.", "free is said only once it is")

        rig.mac.listening = [[node]]
        #expect(await rig.engine.instant("stop port 3000") == "Left it running.")
        #expect(rig.mac.stopped == [71, 71])

        rig.mac.listening = [[PortListener(pid: 9, name: "nginx", user: "root")]]
        #expect(await rig.engine.instant("kill port 80") == "nginx on port 80 isn't yours to stop.")
        rig.mac.listening = [[PortListener(pid: 4242, name: "tishka", user: "me")]]
        #expect(await rig.engine.instant("kill port 80") == "tishka on port 80 isn't yours to stop.")
        rig.mac.listening = []
        #expect(await rig.engine.instant("kill port 80") == "Nothing is listening on port 80.")
        #expect(rig.questions.count == 3)
    }

    @Test func musicGoesThroughWhateverIsConnected() async {
        #expect(await rig.engine.instant("pause the music") == "I can't control music yet.")
        rig.engine.musicControl = { [mac = rig.mac] command in
            mac.calls.append(command)
            return command == "previous" ? nil : "Midnight City\nM83"
        }
        #expect(await rig.engine.instant("pause") == "Paused Midnight City M83.")
        #expect(await rig.engine.instant("Tishka, play the music") == "Playing Midnight City M83.")
        #expect(await rig.engine.instant("skip this song") == "Now: Midnight City M83.")
        #expect(await rig.engine.instant("previous track") == "Nothing is playing in Spotify or Music.")
        #expect(rig.mac.calls == ["pause", "play", "next", "previous"])
    }

    @Test func anyFailureGivesTheOneSentence() async {
        rig.mac.fails = true
        for said in ["dark mode", "sleep display", "what's on port 3000", "copy the text on screen"] {
            #expect(await rig.engine.instant(said) == "That didn't work. macOS may need to allow Tishka first.")
        }
        let outcome = await rig.engine.run(task: "eject all")
        #expect(outcome == HandsOutcome(state: .failed, error: "That didn't work. macOS may need to allow Tishka first."))
    }

    @Test func aMacCommandThatAsksWaitsItsTurn() async {
        rig.llm.then(.hang)
        async let running = rig.engine.run(task: "something long")
        await rig.eventually("the task is running") { rig.llm.requests.count == 1 }
        #expect(await rig.engine.instant("empty the trash") == "My hands are busy with another task. Press Esc twice to stop it.")
        #expect(await rig.engine.instant("dark mode") == "Dark mode.", "what needs no question does not wait")
        rig.engine.stop()
        _ = await running
    }

    @Test func commandsAreUnderstoodInRussianToo() async {
        rig.mac.text = ["раз", "два"]
        rig.desktop.running = [HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 2)]
        #expect(await rig.engine.instant("Тишка, скопируй текст с экрана, пожалуйста") == "Copied 2 lines from your screen.")
        #expect(await rig.engine.instant("Открой сафари") == "Opened сафари.")
        #expect(await rig.engine.instant("открой папку Загрузки") == "Opened Загрузки.")
        #expect(rig.desktop.opened == [.path("/Applications/Test Safari.app"), .path("/Users/me/Downloads")])
        #expect(await rig.engine.instant("закрой сафари") == "Quit Safari.")
        #expect(await rig.engine.instant("прокрути немного вниз") == "Done.")
        #expect(await rig.engine.instant("следующая вкладка") == "Done.")
        #expect(await rig.engine.instant("нажми cmd+q") == "OK, I left it.")
        #expect(rig.desktop.inputs == [.scroll(at: CGPoint(x: 7, y: 9), direction: .down, amount: 2, modifiers: []),
                                       .key(KeyCombo(modifiers: .control, key: "tab"), repeats: 1)])
        #expect(await rig.engine.instant("открой календарь и перенеси встречу на три") == nil, "a sentence that only begins like a command is a task")
    }
}
