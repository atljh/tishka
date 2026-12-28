import CoreGraphics
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// Collects events instead of sending them: nothing in these tests reaches the system.
@MainActor final class EventSink {
    var events: [CGEvent] = []
    /// Runs right after event number n: the place to stop something half way, however busy the machine is.
    var after: (Int) -> Void = { _ in }

    func input(pace: NativeInput.Pace = NativeInput.Pace(key: 0.001, chunk: 0.001, click: 0.001, scroll: 0.001, drag: 0.001),
               layout: KeyLayout = KeyLayout()) -> NativeInput {
        NativeInput(pace: pace, layout: { layout }, post: { [unowned self] in
            events.append($0)
            after(events.count)
        })
    }

    /// Lets `act` go on until event number `last` is out, and stops it there.
    func stopping(at last: Int, _ act: @escaping @MainActor () async throws -> Void) async {
        events = []
        var going: Task<Void, any Error>?
        after = { if $0 == last { going?.cancel() } }
        going = Task { try await act() }   // it begins once this waits for it
        _ = await going?.result
    }

    var types: [CGEventType] { events.map(\.type) }

    /// Waits until `condition` holds; a few seconds at most.
    func eventually(_ condition: () -> Bool) async {
        for _ in 0..<3000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
    }
}

extension CGEvent {
    var typed: String {
        var length = 0
        var units = [UniChar](repeating: 0, count: 40)
        keyboardGetUnicodeString(maxStringLength: 40, actualStringLength: &length, unicodeString: &units)
        return String(utf16CodeUnits: units, count: length)
    }
    var keyCode: Int64 { getIntegerValueField(.keyboardEventKeycode) }
    var clicks: Int64 { getIntegerValueField(.mouseEventClickState) }
    var isTishkas: Bool { getIntegerValueField(.eventSourceUserData) == NativeInput.tag }
    /// The modifier keys only: the system adds bits of its own to some events.
    var modifiers: CGEventFlags { flags.intersection([.maskCommand, .maskControl, .maskAlternate, .maskShift, .maskSecondaryFn]) }
}

@MainActor @Suite struct NativeInputTests {
    let sink = EventSink()

    // MARK: - Keys

    /// By the keys it takes on this keyboard: one of them turns the microphone on for every app.
    @Test func hisOwnShortcutsAreTheUsersToPress() async throws {
        let layout = KeyLayout(current: ["m": .init(code: UInt16(HotKey.micMute.keyCode)), "t": .init(code: 17)])
        for own in [HotKey.handsFree, .chat, .chatToo, .micMute] {
            let combo = KeyCombo(modifiers: own.modifiers, key: own == .micMute ? "m" : "space")
            await #expect(throws: HandsError.self, "\(combo)") { try await sink.input(layout: layout).key(combo, repeats: 1) }
            await #expect(throws: HandsError.self, "\(combo)") { try await sink.input(layout: layout).hold(combo, seconds: 1) }
        }
        #expect(sink.events.isEmpty)
        try await sink.input(layout: layout).key(KeyCombo(modifiers: .command, key: "t"), repeats: 1)
        #expect(sink.events.count == 2)
    }

    /// The first key can make a page bring another tab forward, where the rest would be sent line by line.
    @Test func theRestOfATextIsNotTypedOnceTheKeyboardHasGoneElsewhere() async throws {
        for text in ["ok\n#\n", String(repeating: "abcdefgh", count: 500)] {
            sink.events = []
            await #expect(throws: HandsError("the keyboard went to something else, so the rest was not typed; look again first", partly: true)) {
                try await sink.input().type(text) { sink.events.count < 2 }
            }
            #expect(sink.types == [.keyDown, .keyUp])
        }
        await #expect(throws: HandsError("the keyboard went to something else, so the rest was not typed; look again first")) { try await sink.input().type("ok") { false } }
        #expect(sink.types == [.keyDown, .keyUp])
    }

    @Test func aShortcutPressesTheKeyThisKeyboardTypesTheLetterWith() async throws {
        // A French keyboard: A sits where Q does on a US one.
        let azerty = KeyLayout(current: ["a": .init(code: 12), "q": .init(code: 0), "1": .init(code: 18, shift: true)])
        try await sink.input(layout: azerty).key(KeyCombo(modifiers: .command, key: "a"), repeats: 2)
        #expect(sink.types == [.keyDown, .keyUp, .keyDown, .keyUp])
        #expect(sink.events.allSatisfy { $0.keyCode == 12 && $0.modifiers == .maskCommand && $0.isTishkas })

        sink.events = []
        try await sink.input(layout: azerty).key(KeyCombo(modifiers: .command, key: "1"), repeats: 1)
        #expect(sink.events.allSatisfy { $0.keyCode == 18 && $0.modifiers == [.maskCommand, .maskShift] }, "a digit that needs Shift there gets Shift")
    }

    @Test func aKeyboardWithoutLatinLettersFallsBackOnTheLatinLayout() async throws {
        let russian = KeyLayout(current: ["ф": .init(code: 0), "ё": .init(code: 50)], latin: ["a": .init(code: 0), "t": .init(code: 17)])
        let input = sink.input(layout: russian)
        try await input.key(KeyCombo(modifiers: [.command, .shift], key: "t"), repeats: 1)
        try await input.key(KeyCombo(key: "ё"), repeats: 1)
        try await input.key(KeyCombo(modifiers: .command, key: "+"), repeats: 1)
        #expect(sink.events.map(\.keyCode) == [17, 17, 50, 50, 24, 24])
        #expect(sink.events[0].modifiers == [.maskCommand, .maskShift] && sink.events[2].modifiers == [])
        #expect(sink.events[4].modifiers == [.maskCommand, .maskShift], "plus is Shift and the equals key, as a person would press it")
    }

    @Test func namedKeysSitInTheSamePlaceOnEveryKeyboard() async throws {
        let input = sink.input(layout: KeyLayout(current: ["a": .init(code: 12)]))
        for name in ["return", "kpenter", "tab", "escape", "backspace", "forwarddelete", "pagedown", "f5", "left"] {
            try await input.key(KeyCombo(modifiers: name == "tab" ? [.control, .option] : [], key: name), repeats: 1)
        }
        #expect(sink.events.filter { $0.type == .keyDown }.map(\.keyCode) == [36, 76, 48, 53, 51, 117, 121, 96, 123])
        #expect(sink.events[4].modifiers == [.maskControl, .maskAlternate])
    }

    @Test func aComboThatNamesNoKeyPressesNothing() async {
        let input = sink.input()
        await #expect(throws: HandsError("no key in that combination")) { try await input.key(KeyCombo(modifiers: .command), repeats: 1) }
        await #expect(throws: HandsError("no key on this keyboard is ☃ in that combination")) { try await input.key(KeyCombo(key: "☃"), repeats: 1) }
        await #expect(throws: HandsError.self) { try await input.hold(KeyCombo(modifiers: .shift), seconds: 1) }
        #expect(sink.events.isEmpty)
    }

    @Test func aHeldKeyIsLetGoTheMomentTheTaskIsStopped() async {
        let input = sink.input()
        let holding = Task { try await input.hold(KeyCombo(modifiers: .shift, key: "space"), seconds: 300) }
        await sink.eventually { sink.events.count == 1 }
        #expect(sink.types == [.keyDown] && sink.events[0].keyCode == 49 && sink.events[0].modifiers == .maskShift)
        holding.cancel()
        _ = await holding.result
        #expect(sink.types == [.keyDown, .keyUp] && sink.events[1].keyCode == 49, "Stop never leaves a key down")
        #expect(sink.events.allSatisfy { $0.isTishkas })
    }

    @Test func aHoldEndsByItselfToo() async throws {
        try await sink.input().hold(KeyCombo(key: "a"), seconds: 0.01)
        #expect(sink.types == [.keyDown, .keyUp])
    }

    @Test func whatIsStoppedBeforeItBeganPressesNothing() async {
        let input = sink.input()
        let stopped = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            try? await input.hold(KeyCombo(key: "a"), seconds: 1)
            try? await input.key(KeyCombo(key: "a"), repeats: 2)
            try? await input.type("a")
            try? await input.type("\n")
        }
        await stopped.value
        #expect(sink.events.isEmpty)
    }

    @Test func aStopAfterTheLastKeyIsNoFailure() async throws {
        let input = sink.input(pace: NativeInput.Pace(key: 5, chunk: 5))
        let typing = Task { try await input.type("done") }
        await sink.eventually { sink.events.count == 2 }
        typing.cancel()
        try await typing.value
    }

    // MARK: - Typing

    @Test func textIsTypedAsItsCharactersAndALineBreakIsAReturnPress() async throws {
        let first = "héllo wörld, привет 👨‍👩‍👧‍👦 and more"
        try await sink.input().type(first + "\n\nsecond line")
        let downs = sink.events.filter { $0.type == .keyDown }
        #expect(sink.events.count == downs.count * 2 && sink.types.enumerated().allSatisfy { $0.element == ($0.offset % 2 == 0 ? .keyDown : .keyUp) })
        let returns = downs.indices.filter { downs[$0].keyCode == 36 }
        #expect(returns.count == 2, "one Return per line break")
        let text = downs.filter { $0.keyCode != 36 }
        #expect(text.map(\.typed).joined() == first + "second line")
        #expect(text.allSatisfy { $0.typed.utf16.count <= 16 && !$0.typed.isEmpty })
        #expect(text.map(\.typed).contains { $0.contains("👨‍👩‍👧‍👦") }, "a character is never cut in two")
        // No modifier flags, whatever the user happens to be holding: text must not turn into shortcuts.
        #expect(sink.events.allSatisfy { $0.modifiers == [] && $0.isTishkas })
    }

    /// The Calculator took only the 4 of "48*25=" while it came in one event.
    @Test func whatIsNoTextGetsOneCharacterAtATime() async throws {
        try await sink.input().type("48*25=", intoText: false)
        #expect(sink.events.filter { $0.type == .keyDown }.map(\.typed) == ["4", "8", "*", "2", "5", "="])
        #expect(TypingRules.chunks("d👨‍👩‍👧‍👦", intoText: false) == ["d", "👨‍👩‍👧‍👦"], "a character is never cut in two")
    }

    @Test func typingStopsBetweenChunksAndNeverInsideAPress() async {
        let input = sink.input()
        await sink.stopping(at: 5) { try await input.type(String(repeating: "abcdefgh", count: 40)) }
        #expect(sink.types == [.keyDown, .keyUp, .keyDown, .keyUp, .keyDown, .keyUp])
    }

    // MARK: - Pointer

    @Test func aClickMovesThereThenPressesAndLetsGoOncePerClick() async throws {
        let point = CGPoint(x: 120, y: 340)
        try await sink.input().click(at: point, button: .left, count: 3, modifiers: [.command, .shift])
        #expect(sink.types == [.mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
        #expect(sink.events.allSatisfy { $0.location == point && $0.isTishkas })
        #expect(sink.events.dropFirst().map(\.clicks) == [1, 1, 2, 2, 3, 3])
        #expect(sink.events.dropFirst().allSatisfy { $0.modifiers == [.maskCommand, .maskShift] })
    }

    /// Twelve of them in one reply took half a second longer.
    @Test func aSingleClickWaitsForNothing() async throws {
        let begun = ContinuousClock.now
        try await sink.input(pace: NativeInput.Pace(click: 5)).click(at: .zero, button: .left, count: 1, modifiers: [])
        #expect(ContinuousClock.now - begun < .seconds(4))
    }

    @Test func aStopComesBetweenTwoClicksAndTwoNotches() async {
        let input = sink.input()
        let rows: [(events: Int, act: @MainActor () async throws -> Void)] = [
            (3, { try await input.click(at: .zero, button: .left, count: 3, modifiers: []) }),
            (2, { try await input.scroll(at: .zero, direction: .down, amount: 3, modifiers: []) }),
        ]
        for row in rows {
            await sink.stopping(at: row.events, row.act)
            #expect(sink.events.count == row.events, "moved there, and did it once")
        }
    }

    @Test func rightAndMiddleClicksUseTheirOwnButtons() async throws {
        let input = sink.input()
        try await input.click(at: .zero, button: .right, count: 1, modifiers: [])
        try await input.click(at: .zero, button: .middle, count: 1, modifiers: [])
        #expect(sink.types == [.mouseMoved, .rightMouseDown, .rightMouseUp, .mouseMoved, .otherMouseDown, .otherMouseUp])
        #expect(sink.events[4].getIntegerValueField(.mouseEventButtonNumber) == 2)
    }

    @Test func aDragGoesDownAtTheStartAndUpAtTheEnd() async throws {
        try await sink.input().drag(from: CGPoint(x: 10, y: 20), to: CGPoint(x: 130, y: 80), modifiers: .option)
        #expect(sink.types == [.mouseMoved, .leftMouseDown] + Array(repeating: .leftMouseDragged, count: 12) + [.leftMouseUp])
        #expect(sink.events[1].location == CGPoint(x: 10, y: 20) && sink.events[2].location == CGPoint(x: 20, y: 25))
        #expect(sink.events.last?.location == CGPoint(x: 130, y: 80))
        #expect(sink.events.dropFirst().allSatisfy { $0.modifiers == .maskAlternate })
    }

    @Test func aDragThatIsStoppedHalfWayStillLetsGoOfTheButton() async {
        let input = sink.input()
        await sink.stopping(at: 5) { try await input.drag(from: .zero, to: CGPoint(x: 120, y: 0), modifiers: []) }
        #expect(sink.types == [.mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseDragged, .leftMouseDragged, .leftMouseUp])
        #expect(sink.events.last?.location == CGPoint(x: 30, y: 0), "it lets go where it got to")
    }

    @Test func scrollingIsNotchesOfThreeLines() async throws {
        let input = sink.input()
        try await input.scroll(at: CGPoint(x: 5, y: 6), direction: .down, amount: 3, modifiers: [])
        try await input.scroll(at: CGPoint(x: 5, y: 6), direction: .left, amount: 1, modifiers: .shift)
        #expect(sink.types == [.mouseMoved, .scrollWheel, .scrollWheel, .scrollWheel, .mouseMoved, .scrollWheel])
        #expect(sink.events[1].getIntegerValueField(.scrollWheelEventDeltaAxis1) == -3 && sink.events[1].getIntegerValueField(.scrollWheelEventDeltaAxis2) == 0)
        #expect(sink.events[5].getIntegerValueField(.scrollWheelEventDeltaAxis2) == 3 && sink.events[5].modifiers == .maskShift)
        try await input.scroll(at: .zero, direction: .up, amount: 1, modifiers: [])
        try await input.scroll(at: .zero, direction: .right, amount: 1, modifiers: [])
        #expect(sink.events[7].getIntegerValueField(.scrollWheelEventDeltaAxis1) == 3 && sink.events[9].getIntegerValueField(.scrollWheelEventDeltaAxis2) == -3)
        #expect(sink.events.allSatisfy { $0.isTishkas })
    }
}

@MainActor @Suite struct KeyLayoutTests {
    @Test func aKeyIsLookedUpInTheLayoutInUseFirst() {
        let layout = KeyLayout(current: ["a": .init(code: 12), "é": .init(code: 19)], latin: ["a": .init(code: 0), "z": .init(code: 6)])
        #expect(layout.key("a") == .init(code: 12) && layout.key("é") == .init(code: 19) && layout.key("z") == .init(code: 6))
        #expect(layout.key("return") == .init(code: 36) && layout.key("f13") == .init(code: 105), "named keys do not move")
        // No layout at all: where the keys sit on a US keyboard.
        #expect(KeyLayout().key("v") == .init(code: 9) && KeyLayout().key("?") == .init(code: 44, shift: true))
        #expect(KeyLayout().key("ж") == nil && KeyLayout().key("") == nil)
    }

    @Test func aShortcutIsTheKeyTheSystemWillReadAsThatLetter() {
        // A Russian keyboard: Й is typed with the Q key, and with Command down the keyboard reads as a Latin one.
        let russian = KeyLayout(current: ["й": .init(code: 12), ".": .init(code: 26, shift: true), "+": .init(code: 24, shift: true)],
                                latin: ["q": .init(code: 12), ".": .init(code: 47)],
                                command: ["q": .init(code: 12), ".": .init(code: 47), "=": .init(code: 24)], control: ["q": .init(code: 12)])
        #expect(russian.key("й") == .init(code: 12), "alone it is only a letter")
        #expect(russian.key("й", with: .command) == nil && russian.key("й", with: [.control, .shift]) == nil,
                "cmd+й would quit the app, and the rules never saw a cmd+q")
        #expect(russian.key("q", with: [.command, .shift]) == .init(code: 12))
        #expect(russian.key(".", with: .command) == .init(code: 47), "the key that says . with Command down, not the one that types it")
        #expect(russian.key("+", with: .command) == .init(code: 24, shift: true), "a key that says no letter is still found by what it types")
        // A Hebrew keyboard types / with the Q key.
        let hebrew = KeyLayout(current: ["/": .init(code: 12)], latin: ["/": .init(code: 44)],
                               command: ["q": .init(code: 12), "/": .init(code: 44)], control: ["q": .init(code: 12)])
        #expect(hebrew.key("/") == .init(code: 12))
        #expect(hebrew.key("/", with: .command) == .init(code: 44) && hebrew.key("/", with: .control) == .init(code: 44))
    }

    @Test func aRefusedShortcutPressesNothing() async {
        let sink = EventSink()
        let russian = KeyLayout(current: ["й": .init(code: 12)], command: ["q": .init(code: 12)])
        await #expect(throws: HandsError("no key on this keyboard is й in that combination")) {
            try await sink.input(layout: russian).key(KeyCombo(modifiers: .command, key: "й"), repeats: 1)
        }
        #expect(sink.events.isEmpty)
    }

    @Test func theLayoutOfThisMacTypesLatinLettersAndDigits() {
        let layout = KeyLayout.system()
        // A session with no keyboard at all (some build machines) has no layout to read.
        guard !layout.latin.isEmpty else { return }
        for character in "abcdefghijklmnopqrstuvwxyz0123456789" { #expect(layout.latin[String(character)] != nil, "\(character)") }
        #expect(layout.latin.values.allSatisfy { $0.code <= 50 || $0.code == 93 || $0.code == 94 }, "never a keypad key")
        #expect(!layout.current.keys.contains { $0.unicodeScalars.contains { $0.value <= 0x20 } }, "keys that type nothing visible are not character keys")
        // Whatever keyboard this is, every Latin letter has a key of its own for shortcuts.
        let letters = "abcdefghijklmnopqrstuvwxyz".map { String($0) }
        for held in [KeyModifiers.command, .control] {
            #expect(Set(letters.compactMap { layout.key($0, with: held)?.code }).count == 26)
        }
        #expect(layout.command.isEmpty || letters.allSatisfy { layout.command[$0] != nil })
        #expect(layout.control.isEmpty || letters.allSatisfy { layout.control[$0] != nil }, "a letter key says its control character")
        // Return and Tab say ^M and ^I too: "ctrl+m" must never press Return.
        #expect(letters.allSatisfy { !KeyCombo.fixedCodes.values.contains(layout.key($0, with: .control)?.code ?? 0) })
    }
}
