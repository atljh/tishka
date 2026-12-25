import AppKit
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// Pasting, on a pasteboard of its own: the user's clipboard is never touched, and no key is pressed.
@MainActor @Suite struct PasterTests {
    private static let custom = NSPasteboard.PasteboardType("dev.tishka.test.custom")
    private let mail = FrontApp(bundleID: "com.apple.mail", name: "Mail")

    /// A paster with Mail in front.
    private func typist(_ pasteboard: NSPasteboard, front: FrontApp? = FrontApp(bundleID: "com.apple.mail", name: "Mail"),
                        problem: VoiceProblem? = nil, field: NSTextView? = nil, press: @escaping @MainActor () -> Bool = { true }) -> Paster {
        Paster(pasteboard: pasteboard, restoreAfter: 0.01, front: { front }, problem: { problem }, ownField: { field }, press: press)
    }

    /// A private pasteboard holding what a user might have copied: text in two flavours.
    private func clipboard() -> NSPasteboard {
        let pasteboard = NSPasteboard.withUniqueName()
        let item = NSPasteboardItem()
        item.setString("what the user copied", forType: .string)
        item.setData(Data([1, 2, 3]), forType: Self.custom)
        pasteboard.clearContents()
        pasteboard.writeObjects([item])
        return pasteboard
    }

    @Test func theTextGoesThroughTheClipboardAndTheClipboardComesBack() async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        var seen: (text: String?, types: [NSPasteboard.PasteboardType])?
        let paster = typist(pasteboard) {
            seen = (pasteboard.string(forType: .string), pasteboard.types ?? [])   // what the front app would paste
            return true
        }
        #expect(await paster.paste("dictated text", into: mail) == nil)
        #expect(seen?.text == "dictated text")
        // Marked so that clipboard managers keep it out of their history.
        #expect(seen?.types.contains(Paster.transient) == true)
        #expect(seen?.types.contains(Paster.concealed) == true)
        // And afterwards everything the user had is back, every flavour of it.
        #expect(pasteboard.string(forType: .string) == "what the user copied")
        #expect(pasteboard.data(forType: Self.custom) == Data([1, 2, 3]))
        #expect(pasteboard.types?.contains(Paster.transient) == false)
    }

    /// The system names no app in front, neither when the key went down nor now: two unknowns are not one place.
    @Test(arguments: [nil, FrontApp()])
    func whereNobodyKnowsTheAppNothingIsPressed(app: FrontApp?) async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        var pressed = false
        let problem = await typist(pasteboard, front: app) {
            pressed = true
            return true
        }.paste("dictated text", into: app)
        #expect(problem == .anotherApp && !pressed)
        #expect(pasteboard.string(forType: .string) == "dictated text")
    }

    @Test func aCopiedPasswordStaysMarkedAsOne() async {
        // Password managers declare the mark and put nothing in it: that it is there is what counts.
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.string, Paster.concealed], owner: nil)
        pasteboard.setString("hunter2", forType: .string)
        #expect(pasteboard.pasteboardItems?.first?.data(forType: Paster.concealed) == nil)
        #expect(await typist(pasteboard).paste("dictated text", into: mail) == nil)
        #expect(pasteboard.string(forType: .string) == "hunter2")
        #expect(pasteboard.types?.contains(Paster.concealed) == true)
    }

    @Test func somethingCopiedInTheMeantimeIsNotOverwritten() async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let paster = typist(pasteboard) {
            pasteboard.clearContents()
            pasteboard.setString("copied a moment later", forType: .string)
            return true
        }
        #expect(await paster.paste("dictated text", into: mail) == nil)
        #expect(pasteboard.string(forType: .string) == "copied a moment later")
    }

    /// Many an app hands over what was copied in it only when somebody asks, and that one hangs.
    @Test func aClipboardWhoseAppHangsHoldsNothingUp() async {
        let pasteboard = clipboard(), hangs = DispatchSemaphore(value: 0)
        defer { pasteboard.releaseGlobally() }
        var seen: String?
        let paster = Paster(pasteboard: pasteboard, restoreAfter: 0.01, readsFor: 0.05, front: { [mail] in mail }, problem: { nil }, ownField: { nil },
                            press: { seen = pasteboard.string(forType: .string); return true }, read: { _ in hangs.wait(); return [] })
        #expect(await paster.paste("dictated text", into: mail) == nil && seen == "dictated text")
        #expect(pasteboard.string(forType: .string) == nil, "what it never said cannot be put back; his words do not stay there instead")
        hangs.signal()
    }

    /// Reading it can take a moment, and that is time enough to go elsewhere.
    @Test func whoHasGoneElsewhereMeanwhileIsNotTypedAt() async {
        let pasteboard = clipboard(), asked = DispatchSemaphore(value: 0)
        defer { pasteboard.releaseGlobally() }
        var pressed = false
        let paster = Paster(pasteboard: pasteboard, restoreAfter: 0.01,
                            front: { [mail] in asked.wait(timeout: .now()) == .success ? FrontApp(bundleID: "com.apple.Terminal", name: "Terminal") : mail },
                            problem: { nil }, ownField: { nil }, press: { pressed = true; return true }, read: { asked.signal(); return Paster.contents(of: $0) })
        #expect(await paster.paste("dictated text", into: mail) == .anotherApp && !pressed)
        #expect(pasteboard.string(forType: .string) == "dictated text")
    }

    @Test func anEmptyClipboardIsEmptyAgainAfterwards() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        #expect(await typist(pasteboard).paste("dictated text", into: mail) == nil)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect((pasteboard.pasteboardItems ?? []).isEmpty)
    }

    @Test(arguments: [VoiceProblem.secureInput, .accessibility])
    func whenTypingIsNotPossibleNothingIsTouched(problem: VoiceProblem) async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let before = pasteboard.changeCount
        var pressed = false
        let paster = typist(pasteboard, problem: problem) {
            pressed = true
            return true
        }
        #expect(await paster.paste("dictated text", into: mail) == problem)
        #expect(!pressed)
        #expect(pasteboard.changeCount == before)
    }

    @Test func aKeyThatCouldNotBePressedLeavesTheClipboardAsItWas() async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        #expect(await typist(pasteboard, press: { false }).paste("dictated text", into: mail) == .failed)
        #expect(pasteboard.string(forType: .string) == "what the user copied")
    }

    /// The user has gone elsewhere, a password field there included: nothing is typed, nothing is lost.
    @Test(arguments: [nil, VoiceProblem.secureInput, .accessibility])
    func inAnotherAppNoKeyIsPressedAndTheTextWaitsOnTheClipboard(problem: VoiceProblem?) async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        var pressed = false
        let paster = typist(pasteboard, front: FrontApp(bundleID: "com.apple.Terminal", name: "Terminal"), problem: problem) {
            pressed = true
            return true
        }
        #expect(await paster.paste(" rm nothing", into: mail) == .anotherApp)    // the space was to part it from the dictation before
        #expect(!pressed)
        #expect(pasteboard.string(forType: .string) == "rm nothing")
        #expect(pasteboard.types?.contains(Paster.transient) == false)   // the user will want to find it again
    }

    @Test func theSamePlaceIsTheSameAppWhateverItsWindowIsCalledByNow() async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let safari = FrontApp(bundleID: "com.apple.Safari", name: "Safari")
        var before = safari
        before.windowTitle = "Inbox (3) - Gmail"
        #expect(await typist(pasteboard, front: safari).paste("dictated text", into: before) == nil)
        // Apps without a bundle go by their name; no app at all is no place to type into.
        #expect(await typist(pasteboard, front: FrontApp(name: "one")).paste("dictated text", into: FrontApp(name: "two")) == .anotherApp)
        #expect(await typist(pasteboard, front: nil).paste("dictated text", into: mail) == .anotherApp)
    }

    @Test func hisOwnTextFieldIsTypedIntoDirectly() async {
        // Never shown: a text view by itself is enough to take text.
        let field = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 40))
        field.string = "Hello world"
        field.setSelectedRange(NSRange(location: 5, length: 0))
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let before = pasteboard.changeCount
        var pressed = false
        // No Accessibility is needed for his own field, and the clipboard stays out of it.
        let tishka = FrontApp(bundleID: AppInfo.bundleID, name: AppInfo.name)
        let paster = typist(pasteboard, front: tishka, problem: .accessibility, field: field) {
            pressed = true
            return true
        }
        #expect(paster.typesIntoOwnField)
        #expect(await paster.paste(", dear", into: tishka) == nil)
        #expect(field.string == "Hello, dear world")
        #expect(!pressed)
        #expect(pasteboard.changeCount == before)

        // A password field of his own is still a password field.
        #expect(await typist(pasteboard, front: tishka, problem: .secureInput, field: field).paste("secret", into: tishka) == .secureInput)
        #expect(field.string == "Hello, dear world")

        // What was dictated into Mail does not land in his chat because that has been opened since.
        #expect(await paster.paste("Dear Anna", into: mail) == .anotherApp)
        #expect(field.string == "Hello, dear world")
    }

    @Test func thePasteKeyIsAKeyOfTheCurrentLayout() {
        // Reads the keyboard layout; presses nothing. On QWERTY-like layouts (Russian included) it is key 9.
        let key = Paster.pasteKey()
        #expect(key < 127)
        print("voice tests: the key that types v for a shortcut in the current layout is \(key)")
    }
}
