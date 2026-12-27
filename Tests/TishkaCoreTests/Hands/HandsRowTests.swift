import Foundation
import Testing
@testable import TishkaCore

/// Time goes by itself, and at some moment of it something happens on the Mac.
private final class EventfulClock: HandsClock, @unchecked Sendable {
    private let leaping = LeapingClock(), at: Int, event: @MainActor @Sendable () -> Void
    init(at ms: Int, _ event: @escaping @MainActor @Sendable () -> Void) { (at, self.event) = (ms, event) }
    var now: Date { leaping.now }
    func sleep(until deadline: Date) async throws {
        try await leaping.sleep(until: deadline)
        if leaping.passed >= at { await event() }
    }
}

private let safari = HandsApp(name: "Safari", bundleID: "com.apple.Safari", pid: 41), spotify = HandsApp(name: "Spotify", bundleID: "com.spotify.client", pid: 42)

@MainActor private func rig(clock: (any HandsClock)? = LeapingClock(), pauses: HandsPauses = .none) -> Rig {
    let rig = Rig(clock: clock, pauses: pauses)
    for app in ["Photos", "Messages", "Mail", "TextEdit", "Calendar", "Spotify", "Keynote", "Pages", "Numbers", "Image Capture", "Calculator", "Script Editor", "QuickTime Player", "zoom.us",
                "Microsoft Word", "Google Chrome", "Google Chat", "Mission Control"] {
        rig.desktop.installed[app] = "/System/Applications/\(app).app"
    }
    return rig
}

/// Several commands in one sentence: windows that go somewhere, what the Mac does by itself, and what is told of it.
@MainActor @Suite(.timeLimit(.minutes(5)), .enabled(if: !onWindows, "his hands open the Mac's paths, and are not there")) struct HandsRowTests {
    @Test func windowsGoSideBySide() async {
        let rig = rig()
        rig.mac.windowless = 2
        #expect(await rig.tell("Safari on the left, then volume 30") == "Done.")
        #expect(rig.desktop.opened == [.path("/Applications/Test Safari.app")] && rig.mac.calls == ["window left", "sound level(30)"])
        rig.mac.windowless = 10_000
        #expect(await rig.tell("open Safari and maximize it") == "There is no window here that I can move. Before that I did: Opening Safari.")
        #expect(await rig.tell("the button on the left") == nil)
        #expect(await rig.tell("volume 30 and dark mode") == "Done.")
        rig.mac.windowless = 0
        rig.desktop.granted.accessibility = false
        #expect(await rig.tell("window left")?.hasPrefix("I can't move windows yet.") == true)
        #expect(await rig.tell("volume 20 and light mode") == "Done.", "nothing of that takes a permission")
    }

    /// "Move the text to the left" is about the document, and TextEdit is not called that. Nor is "it" a window, unless they
    /// have just opened one. "The word on the left" is one of the things on the screen, whatever app is called so.
    @Test func whatIsMovedIsAWindowOnlyWhereItIsCalledThat() async {
        let rig = rig()
        for said in ["move the text to the left", "move the image to the right", "put the note on the right", "text on the left and image on the right",
                     "put the text and the image side by side", "move it to the top", "center it", "maximize it", "сдвинь его влево",
                     "open the photo on the left", "open the photos on the right", "show the photo on the right", "открой фото справа", "the photo on the left", "The word on the left.",
                     "the pictures on the right", "put text on the left and photos on the right", "photo next to text", "center the text", "maximize the image", "разверни ответ подробнее",
                     "поставь фото по центру", "передвинь окно правее", "center the pictures", "put the photos on the left", "move the numbers to the right", "put the pictures in the middle",
                     "move the pages to the top", "put the photos on the left and the numbers on the right", "put the photos and the text side by side", "maximize the player", "maximize the editor",
                     "поставь картинки по центру", "разверни картинки", "сдвинь картинки вправо", "send the mail right back", "put Safari right back", "maximize this window of mine",
                     // Said of the app that has just come forward, and not of the music.
                     "Zoom on the left and mute", "put Keynote on the left and play", "YouTube on the right, pause", "Зум слева и пауза", "открой ютуб и поставь на паузу",
                     "открой ютуб и включи следующую"] {
            #expect(await rig.tell(said) == nil && rig.desktop.opened.isEmpty && rig.mac.calls.isEmpty, "\(said)")
            rig.desktop.opened = []; rig.mac.calls = []
        }
        for (said, did) in [("Chrome on the left and Word on the right", ["window left", "window right"]), ("open Notes and move it to the left", ["window left"]),
                            ("открой Заметки и поставь его справа", ["window right"]), ("maximize Safari", ["window full"]), ("put the calculator in the middle of the screen", ["window center"]),
                            ("put Safari on the left side of my screen", ["window left"]), ("Safari on the top and Notes at the bottom", ["window top", "window bottom"]),
                            ("разверни Сафари", ["window full"]), ("Safari on the left and the calendar on the right", ["window left", "window right"]),
                            ("open the calendar on the left and Notes on the right", ["window left", "window right"]), ("open the calculator on the left", ["window left"]),
                            ("put the notes on the left and Safari on the right", ["window left", "window right"]), ("put the photos and Notes side by side", ["window left", "window right"]),
                            ("Google Chat on the left and Notes on the right", ["window left", "window right"]), ("move the Safari window to the left", ["window left"]),
                            ("Maximize the Notes window.", ["window full"]), ("разверни окно Сафари", ["window full"]), ("перемести окно Сафари влево", ["window left"]),
                            ("send Safari to the left", ["window left"]), ("отправь Сафари направо", ["window right"]), ("Перемести Сафари в левую половину экрана", ["window left"]), ("поставь Сафари по центру, а потом Заметки снизу", ["window center", "window bottom"])] {
            rig.mac.calls = []
            #expect(await rig.tell(said) == "Done." && rig.mac.calls == did, "\(said): \(rig.mac.calls)")
        }
    }

    @Test func aWindowIsPutWhereItIsToldTo() {
        let screen = CGRect(x: 100, y: 30, width: 1001, height: 800), window = CGRect(x: 5, y: 6, width: 400, height: 900)
        func at(_ place: WindowPlace) -> [CGFloat] { let f = place.frame(of: window, in: screen); return [f.minX, f.minY, f.width, f.height] }
        #expect(at(.left) == [100, 30, 501, 800])
        #expect(at(.right) == [601, 30, 500, 800])
        #expect(at(.top) == [100, 30, 1001, 400])
        #expect(at(.bottom) == [100, 430, 1001, 400])
        #expect(at(.full) == [100, 30, 1001, 800])
        #expect(at(.center) == [401, 30, 400, 800])
        // A display to the left of the main one and higher up: both of its numbers begin below zero.
        #expect(WindowPlace.right.frame(of: window, in: CGRect(x: -1920, y: -300, width: 1920, height: 1055)) == CGRect(x: -960, y: -300, width: 960, height: 1055))
    }

    /// An app that was not open takes a second and a half to come up. Until then the one they had is in front.
    @Test func onlyTheWindowOfTheAppThatWasOpenedIsMoved() async {
        var desktop: FakeDesktop?, moved: [String] = []
        let rig = rig(clock: EventfulClock(at: 1500) { desktop?.front = safari }, pauses: HandsPauses())
        desktop = rig.desktop
        (rig.desktop.opens, rig.desktop.opensAtOnce) = (safari, false)
        rig.mac.whilePlacing = { moved.append("\(rig.desktop.front?.name ?? "-") \($0)") }
        #expect(await rig.tell("Safari on the left") == "Done." && moved == ["Safari left"], "\(moved)")
    }

    /// As long as a button in it would get.
    @Test func aWindowMayTakeAWhile() async {
        let clock = LeapingClock(), rig = rig(clock: clock)
        rig.mac.whilePlacing = { _ in rig.mac.windowless = clock.passed < 2500 ? 1 : 0 }
        #expect(await rig.tell("Safari on the left and Notes on the right") == "Done." && rig.mac.calls == ["window left", "window right"] && rig.desktop.opened.count == 2)
    }

    /// The new one takes six tenths of a second. Until then the one they had is in front.
    @Test(arguments: ["new window and move it to the right", "open a new window and put it on the right"])
    func onlyTheNewWindowIsMoved(said: String) async {
        var mac: FakeMac?, moved: [Int] = []
        let rig = rig(clock: EventfulClock(at: 600) { mac?.window = 2 }, pauses: HandsPauses())
        mac = rig.mac
        rig.mac.whilePlacing = { _ in moved.append(rig.mac.window) }
        let answer = await rig.tell(said)
        #expect(answer == "Done." && moved == [2], "\(answer ?? "-") \(moved)")
    }

    /// In the calendar the same key makes an event, and the window they had is no new one.
    @Test func withoutANewWindowTheOldOneStays() async {
        let rig = rig(pauses: HandsPauses())
        rig.desktop.focus = HandsTarget(role: "AXTextArea", element: 1)
        rig.desktop.during = { _ in rig.desktop.focus = HandsTarget(role: "AXTextField", element: 2) }
        #expect(await rig.tell("new window and move it to the right") == nil, "a model may know how")
        rig.llm.can(tools: false)
        let answer = await rig.tell("new window and move it to the right")
        #expect(answer?.hasPrefix("No new window came up.") == true && rig.mac.calls.isEmpty, "\(answer ?? "-") \(rig.mac.calls)")
    }

    /// Whoever takes the mouse meanwhile has another window in hand.
    @Test func nothingIsMovedOnceTheUserIsAtItThemselves() async {
        let rig = rig()
        rig.mac.whilePlacing = { _ in   // there is no window yet, and at the next look it would be there
            if rig.desktop.user.acts == 0 { rig.mac.windowless = 1 }
            rig.desktop.user.acts += 1
        }
        #expect(await rig.tell("open Safari and maximize it") == "You took over, so I stopped. Before that I did: Opening Safari." && rig.mac.calls.isEmpty)
    }

    @Test func whatDidNotHappenIsNotDone() async {
        let rig = rig()
        var asked = 0
        rig.engine.musicControl = { _, _ in asked += 1; return nil }
        rig.desktop.opens = spotify
        #expect(await rig.tell("open Spotify and play music") == nil && asked > 10, "a model finds the button")
        #expect(await rig.tell("pause the music and open Zoom") == nil, "or the video that plays somewhere else")
        rig.llm.can(tools: false)
        #expect(await rig.tell("открой Спотифай и включи музыку") == "Nothing is playing in Spotify or Music. Before that I did: Opening Спотифай.")
        (asked, rig.desktop.opens) = (0, safari)
        #expect(await rig.tell("open Safari and play music")?.hasPrefix("Nothing is playing") == true && asked == 1, "nobody has to come up first")
        // Quiet is what they wanted first, and there is nobody to look for another player.
        rig.desktop.opened = []
        #expect(await rig.tell("pause the music and open Zoom") == "Nothing is playing in Spotify or Music." && rig.desktop.opened == [.path("/System/Applications/zoom.us.app")])
        rig.mac.volume = nil   // a television
        #expect(await rig.tell("volume 30 and dark mode") == "What plays the sound here has no volume that I can set.")
    }

    /// It has only just been opened, and does not know at once what it played last. No other player is to go on instead.
    @Test func aPlayerHasAMomentToWakeUp() async {
        let rig = rig()
        var asked: [MusicPlayer?] = []
        rig.engine.musicControl = { _, player in asked.append(player); return asked.count > 5 ? "Blue Monday" : nil }
        rig.desktop.opens = spotify
        #expect(await rig.tell("open Spotify and play music") == "Done." && asked == Array(repeating: .spotify, count: 6))
    }

    /// The song it skipped to may have no name. And whoever takes the mouse meanwhile has something else in mind.
    @Test func aPlayerIsToldOnce() async {
        let rig = rig()
        var asked: [String] = []
        rig.engine.musicControl = { command, _ in asked.append(command); return asked.count < 4 ? "" : "Blue Monday" }
        rig.desktop.opens = spotify
        #expect(await rig.tell("open Spotify and next song") == "Done." && asked == ["next"])
        rig.engine.musicControl = { command, _ in
            asked.append(command)
            if asked.count == 3 { rig.desktop.user.acts += 1 }
            return asked.count > 10 ? "Blue Monday" : nil
        }
        #expect(await rig.tell("open Spotify and play music")?.hasPrefix("You took over, so I stopped.") == true && asked.count == 3)
    }

    /// To allow it they have been to System Settings, and it was not that window they spoke of.
    @Test func afterThePermissionTheirOwnWindowIsMoved() async {
        var desktop: FakeDesktop?, moved: [String] = []
        let rig = rig(clock: EventfulClock(at: 1000) {
            guard desktop?.granted.accessibility == false else { return }
            desktop?.front = HandsApp(name: "System Settings", bundleID: "com.apple.systempreferences", pid: 43)
            desktop?.granted.accessibility = true
        })
        desktop = rig.desktop
        rig.desktop.granted.accessibility = false
        rig.answers = [true]
        rig.mac.whilePlacing = { moved.append("\(rig.desktop.front?.name ?? "-") \($0)") }
        #expect(await rig.tell("put this window on the left and volume 30") == "Done." && moved == ["TextEdit left"], "\(moved)")
        #expect(rig.questions == ["You are in System Settings now. Go back to TextEdit and carry on?"])
    }

    @Test func thePermissionIsAskedForBeforeTheFirstStep() async {
        let rig = rig()
        rig.desktop.granted.accessibility = false
        _ = await rig.tell("Safari on the left and Notes on the right")
        #expect(!rig.desktop.requested.isEmpty && rig.desktop.opened.isEmpty)
    }

    /// What he cannot find a model looks for, and it reads what is done already.
    @Test func theModelReadsWhereTheWindowWent() async {
        let rig = rig(), said = "Safari on the left and press the green one"
        #expect(await rig.tell(said) == nil)
        rig.llm.then(.says("Pressed."))
        _ = await rig.engine.run(task: said)
        #expect(rig.llm.text(1).contains("0. opened Safari\n0. moved the window in front: left"))
    }

    @Test func theUserReadsWhatWasDone() async {
        let rig = rig()
        rig.mac.whilePlacing = { if $0 == .right { rig.mac.windowless = 10_000 } }
        let answer = await rig.tell("volume 30, Safari on the left and Notes on the right")
        #expect(answer
            == "There is no window here that I can move. Before that I did: Volume 40%, Opening Safari, Moving the window, Opening Notes.")
        rig.mac.fails = true
        let alone = await rig.tell("dark mode")
        #expect(await rig.tell("dark mode and open Safari") == alone, "macOS has refused")
    }

    // MARK: - While the rest of the sentence is still being said

    /// At its end all of it is done, the opening included.
    @Test func whatASentenceBeginsWithIsOpenedAheadOfIt() async {
        let rig = rig()
        rig.desktop.installed["YouTube"] = nil
        for text in ["Open Safari and", "Open Xyzzy and look", "open YouTube and look", "open /nowhere/x.command and look", "press Save and look", "What is open and why",
                     "Photos on the left, but nobody can see them", "Show all windows and click"] { await rig.engine.ahead(text) }
        #expect(rig.desktop.opened.isEmpty, "not known yet, not there, a second tab, a question, no opening, talk, and what goes away again")
        await rig.engine.ahead("Open Safari and find")
        #expect(rig.desktop.opened == [.path("/Applications/Test Safari.app")] && rig.questions.isEmpty && rig.events.isEmpty && !rig.engine.isBusy)
        rig.engine.absence(.locked, true)
        await rig.engine.ahead("Open Safari and find")
        #expect(rig.desktop.opened.count == 1, "nobody is there")
    }

    /// Not while a task runs, nor what needs a yes.
    @Test func aheadStaysBehindTheGate() async {
        let busy = rig()
        busy.llm.then(.hang)
        let task = Task { await busy.engine.run(task: "write to Ana") }
        await busy.eventually("he is at it") { busy.llm.requests.count == 1 }
        await busy.engine.ahead("Open Safari and find")
        #expect(busy.desktop.opened.isEmpty)
        busy.engine.stop()
        _ = await task.value
        let asks = rig()
        asks.desktop.installed["Setup"] = "/Users/me/Downloads/Setup.app"
        await asks.engine.ahead("Open Setup and follow")
        await asks.engine.ahead("Open ~/Downloads/Setup.app and follow")
        #expect(asks.desktop.opened.isEmpty && asks.questions.isEmpty && !asks.engine.isBusy)
    }

    /// Word by word, as the recogniser reads it: nothing is opened that the whole sentence would leave alone.
    @Test(arguments: ["Open the photos and send them to Ana", "Open the photos and then send them to Ana", "Open the downloads and delete them", "Открой фото и обрежь его", "Открой загрузки и удали их"])
    func nothingIsOpenedThatTheWholeSentenceDoesNotOpen(said: String) {
        let words = said.split(separator: " ")
        #expect(InstantCommand.steps(said) == nil && InstantCommand.opening(said) == nil)
        #expect(!(1...words.count).contains { InstantCommand.begun(words.prefix($0).joined(separator: " ")) > 0 })
    }

    @Test func howFarASentenceHasToGet() {
        for (said, begun) in [("Open Notes", 0), ("Open Notes and", 0), ("Open Notes and write", 1), ("Open Notes and find", 0), ("Open Notes and find the", 1), ("Open Notes and then", 0),
                              ("Open Notes and type hello", 2), ("открой Заметки и напиши", 1), ("открой Заметки и найди список", 1), ("open ~/Desktop/a.png and crop", 1), ("google cats and open", 0)] {
            #expect(InstantCommand.begun(said) == begun, "\(said)")
        }
    }

    /// A model that only talks says that it cannot open apps, and at the end of such a sentence none is opened. Where all of
    /// it are commands it takes no model.
    @Test func whereNobodyHasHandsOnlyCommandsBeginEarly() async {
        let rig = rig()
        rig.llm.can(images: false, tools: false)
        for text in ["Open Notes and write", "Open Notes and write a poem", "Открой Заметки и придумай список"] { await rig.engine.ahead(text) }
        #expect(rig.desktop.opened.isEmpty)
        await rig.engine.ahead("Open Notes and type hello")
        #expect(rig.desktop.opened.count == 1)
    }
}
