import AppKit
import Foundation
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// Pasting, on a pasteboard of its own: the user's clipboard is never touched, and no key is pressed.
@MainActor @Suite struct PasterTests {
    private static let custom = NSPasteboard.PasteboardType("dev.tishka.test.custom")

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
        let paster = Paster(pasteboard: pasteboard, restoreAfter: 0.01, problem: { nil }, ownField: { nil }, press: {
            seen = (pasteboard.string(forType: .string), pasteboard.types ?? [])   // what the front app would paste
            return true
        })
        #expect(await paster.paste("dictated text") == nil)
        #expect(seen?.text == "dictated text")
        // Marked so that clipboard managers keep it out of their history.
        #expect(seen?.types.contains(Paster.transient) == true)
        #expect(seen?.types.contains(Paster.concealed) == true)
        // And afterwards everything the user had is back, every flavour of it.
        #expect(pasteboard.string(forType: .string) == "what the user copied")
        #expect(pasteboard.data(forType: Self.custom) == Data([1, 2, 3]))
        #expect(pasteboard.types?.contains(Paster.transient) == false)
    }

    @Test func somethingCopiedInTheMeantimeIsNotOverwritten() async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let paster = Paster(pasteboard: pasteboard, restoreAfter: 0.01, problem: { nil }, ownField: { nil }, press: {
            pasteboard.clearContents()
            pasteboard.setString("copied a moment later", forType: .string)
            return true
        })
        #expect(await paster.paste("dictated text") == nil)
        #expect(pasteboard.string(forType: .string) == "copied a moment later")
    }

    @Test func anEmptyClipboardIsEmptyAgainAfterwards() async {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        let paster = Paster(pasteboard: pasteboard, restoreAfter: 0.01, problem: { nil }, ownField: { nil }, press: { true })
        #expect(await paster.paste("dictated text") == nil)
        #expect(pasteboard.string(forType: .string) == nil)
        #expect((pasteboard.pasteboardItems ?? []).isEmpty)
    }

    @Test(arguments: [VoiceProblem.secureInput, .accessibility])
    func whenTypingIsNotPossibleNothingIsTouched(problem: VoiceProblem) async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let before = pasteboard.changeCount
        var pressed = false
        let paster = Paster(pasteboard: pasteboard, problem: { problem }, ownField: { nil }, press: {
            pressed = true
            return true
        })
        #expect(await paster.paste("dictated text") == problem)
        #expect(!pressed)
        #expect(pasteboard.changeCount == before)
    }

    @Test func aKeyThatCouldNotBePressedLeavesTheClipboardAsItWas() async {
        let pasteboard = clipboard()
        defer { pasteboard.releaseGlobally() }
        let paster = Paster(pasteboard: pasteboard, problem: { nil }, ownField: { nil }, press: { false })
        #expect(await paster.paste("dictated text") == .failed)
        #expect(pasteboard.string(forType: .string) == "what the user copied")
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
        let paster = Paster(pasteboard: pasteboard, problem: { .accessibility }, ownField: { field }, press: {
            pressed = true
            return true
        })
        #expect(paster.typesIntoOwnField)
        #expect(await paster.paste(", dear") == nil)
        #expect(field.string == "Hello, dear world")
        #expect(!pressed)
        #expect(pasteboard.changeCount == before)

        // A password field of his own is still a password field.
        let secure = Paster(pasteboard: pasteboard, problem: { .secureInput }, ownField: { field }, press: { true })
        #expect(await secure.paste("secret") == .secureInput)
        #expect(field.string == "Hello, dear world")
    }

    @Test func thePasteKeyIsAKeyOfTheCurrentLayout() {
        // Reads the keyboard layout; presses nothing. On QWERTY-like layouts (Russian included) it is key 9.
        let key = Paster.pasteKey()
        #expect(key < 127)
        print("voice tests: the key that types v for a shortcut in the current layout is \(key)")
    }
}
