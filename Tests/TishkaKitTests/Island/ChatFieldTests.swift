import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

/// The chat's text field in the panel, with the island's own rules behind it. Nothing reaches the screen, and what is typed
/// goes to the field's editor: no event is made up.
@MainActor @Suite(.serialized) final class ChatFieldTests {
    private final class Clock { var now = Date(timeIntervalSinceReferenceDate: 820_000_000) }

    private let clock = Clock()
    private let panel = StandInPanel()
    private let island: Island
    private let controller: IslandWindowController
    /// What he was asked, and what the field told the island.
    private var asked: [String] = [], told: [IslandAction] = []

    init() {
        _ = NSApplication.shared
        island = Island(now: { [clock] in clock.now })
        controller = IslandWindowController(island: island, settings: SettingsStore(file: nil), panel: panel)
        controller.model.ctx.send = { [weak self] in self?.told.append($0); self?.island.handle($0) }
        // He takes what he is asked, and is at it until the test ends his reply.
        island.effects.sendChat = { [weak self] in
            self?.asked.append($0)
            self?.island.chatHeard($0)
            self?.island.chatReplyBegan()
        }
        controller.show()
    }

    private var field: NSTextField? {
        func find(_ view: NSView) -> NSTextField? { view as? NSTextField ?? view.subviews.lazy.compactMap(find).first }
        return panel.contentView.flatMap(find)
    }
    private var words: String? { field?.stringValue }

    private func type(_ text: String) { field?.currentEditor()?.insertText(text) }
    private func pressReturn() { field?.currentEditor()?.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    private func pressEscape() { field?.currentEditor()?.doCommand(by: #selector(NSResponder.cancelOperation(_:))) }

    /// Waits for SwiftUI to come round. Only a test that fails waits long.
    private func eventually(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<1000 {
            panel.contentView?.layoutSubtreeIfNeeded()
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return false
    }

    /// Whether it is so for a while.
    private func stays(_ condition: () -> Bool) async -> Bool {
        for _ in 0..<20 {
            panel.contentView?.layoutSubtreeIfNeeded()
            guard condition() else { return false }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return true
    }

    /// The colour of what is typed, as it shows.
    private var colour: NSColor? { (field?.currentEditor() as? NSTextView)?.textColor }

    /// Clicks the bar and waits for the field to have the keyboard.
    private func open() async {
        island.handle(.tapBar)
        #expect(await eventually { controller.model.snapshot.chat != nil && field?.currentEditor() != nil && panel.isKeyWindow })
    }

    private func close() async {
        pressEscape()
        #expect(island.snapshot.chat == nil)
        #expect(await eventually { field == nil })
    }

    @Test func returnSendsAndEmptiesTheField() async {
        await open()
        #expect(field?.accessibilityLabel() == tr("Message to Tishka", "Сообщение Тишке"))
        type("what's my next meeting?")
        pressReturn()
        type("and")   // the next message is begun before there is another frame
        #expect(asked == ["what's my next meeting?"] && words == "and")
        #expect(await eventually { controller.model.snapshot.chat?.replying == true })
        #expect(words == "and")
    }

    /// What shows of a long message is as wide as the field. So it is for the next one, though his hands have set to work and
    /// the empty field has another grey prompt.
    @Test func aLongMessageDoesNotRunOverTheFieldsEdge() async throws {
        await open()
        let field = try #require(field), prompt = field.placeholderAttributedString?.string
        /// How far what shows of the text goes beyond the field.
        var over: CGFloat? { field.currentEditor()?.superview.map { $0.frame.width - field.bounds.width } }
        let within = try #require(over)
        type("Order what is on my list with the form on the right. My name is Ana Petrova")
        #expect(await eventually { (field.currentEditor()?.frame.width ?? 0) > field.bounds.width + 100 })
        #expect(over == within)
        pressReturn()
        island.setWork(WorkStatus(doing: "Looking at Google Chrome", task: "Order what is on my list", step: 1))
        #expect(await eventually { field.placeholderAttributedString?.string != prompt })
        type("Find out on Wikipedia when Ada Lovelace was born and write it in my note")
        #expect(await stays { over == within })
    }

    @Test func nothingButBlanksIsNotSent() async {
        await open()
        type("  ")
        pressReturn()
        #expect(asked.isEmpty && words == "")
    }

    @Test func whileHeAnswersTheWordsStayAndAreWrittenOn() async {
        await open()
        island.chatReplyBegan()
        type("and the one after it")
        let written = colour
        pressReturn()
        #expect(asked.isEmpty && words == "and the one after it")
        #expect(await eventually { colour != written }, "it shows that they wait")
        type("?")
        #expect(words == "and the one after it?")
        #expect(await eventually { colour == written })
        // Once he has finished, the same key sends them: whoever writes on is not cut off.
        island.chatReplyEnded()
        #expect(await eventually { controller.model.snapshot.chat?.replying == false })
        #expect(await stays { asked.isEmpty })
        pressReturn()
        #expect(asked == ["and the one after it?"] && words == "")
    }

    /// He may be thinking, or looking over what he is about to say: the user does not have to watch for the moment.
    @Test func whatIsSentWhileHeAnswersGoesOnceHeIsDone() async {
        await open()
        island.chatReplyBegan()
        #expect(await eventually { controller.model.snapshot.chat?.replying == true })
        type("and the one after it")
        let written = colour
        pressReturn()
        #expect(asked.isEmpty && words == "and the one after it")
        island.chatReplyEnded()
        #expect(await eventually { asked == ["and the one after it"] && words == "" })
        type("and then")
        #expect(await eventually { colour == written })
    }

    /// Whoever stops him wants nothing to begin by itself, whatever they had asked for before.
    @Test func afterAStopWhatWaitedStaysInTheField() async {
        await open()
        island.chatReplyBegan()
        #expect(await eventually { controller.model.snapshot.chat?.replying == true })
        type("and the one after it")
        pressReturn()
        island.chatReplyEnded(stopped: true)
        #expect(await eventually { controller.model.snapshot.chat?.replying == false })
        #expect(await stays { asked.isEmpty && words == "and the one after it" })
        // Nor does it go with a later answer.
        island.chatReplyBegan()
        #expect(await eventually { controller.model.snapshot.chat?.replying == true })
        island.chatReplyEnded()
        #expect(await eventually { controller.model.snapshot.chat?.replying == false })
        #expect(await stays { asked.isEmpty && words == "and the one after it" })
    }

    /// His hands are at work for the reply, and can be told what to do otherwise.
    @Test func whileHisHandsWorkTheWordsAreForThem() async {
        await open()
        island.chatReplyBegan()
        island.setWork(WorkStatus(doing: "Opening Mail", task: "open the mail", step: 1))
        #expect(await eventually { field?.placeholderAttributedString?.string == tr("Correct me as I go…", "Поправьте на ходу…") })
        type("no, the calendar")
        pressReturn()
        #expect(asked == ["no, the calendar"] && words == "")
        type("stop")
        pressReturn()
        #expect(asked.count == 1 && told.contains(.stopReply) && words == "")
    }

    /// Whatever his reason.
    @Test func whatHeDoesNotTakeStaysInTheField() async {
        island.effects.sendChat = { [weak self] _ in self?.island.chatNotice("Still thinking about the last one.") }
        await open()
        type("and write Anna that I will be late, but the train is")
        pressReturn()
        #expect(words == "and write Anna that I will be late, but the train is")
        // His notice folds the chat after a while, but not over them.
        clock.now += 60
        island.tick()
        #expect(island.snapshot.chat?.notice != nil)
        type(" moving")
        #expect(words == "and write Anna that I will be late, but the train is moving")
    }

    /// Closing the chat does not stop him: when it is opened again, he is still at the last question.
    @Test func whatIsTypedWhileHeThinksOutOfSightStaysInTheField() async {
        /// A model that takes for ever.
        struct Slow: LLMClient {
            func capabilities() async -> LLMCapabilities {
                try? await Task.sleep(nanoseconds: 600_000_000_000)
                return LLMCapabilities(provider: .claude, images: false, tools: false)
            }
            func complete(_ request: LLMRequest, onText: (@Sendable (String) -> Void)?) async throws -> LLMReply { throw CancellationError() }
        }
        let brain = Brain(llm: Slow(), island: island)
        defer { brain.cancel() }
        island.effects.sendChat = { brain.send($0, onText: nil, onEnd: nil) }
        island.effects.stopReply = { brain.cancel() }
        await open()
        type("what is next?")
        pressReturn()
        #expect(brain.isBusy && words == "")
        await close()
        await open()
        type("and write Anna")
        pressReturn()
        #expect(brain.isBusy && words == "and write Anna")

        // Only "stop" is taken at once: it is about the answer he is at.
        field?.currentEditor()?.selectAll(nil)
        type("Stop!")
        pressReturn()
        #expect(!brain.isBusy && words == "")
        #expect(await eventually { island.snapshot.chat?.replying == false })
        clock.now += 10
        island.tick()
        #expect(island.snapshot.chat?.typing == true, "the field stays for another try")
    }

    /// The Edit menu's shortcuts as a Russian layout says them. The events are handed to the panel, never posted.
    @Test func editingShortcutsWorkWhateverTheLayout() async throws {
        func press(_ says: String, _ letter: String, _ flags: NSEvent.ModifierFlags = .command) async throws {
            // What one key does is undone as one: wait until the last one is over.
            #expect(await eventually { field?.currentEditor()?.undoManager?.groupingLevel == 0 })
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                         characters: says, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)
            #expect(panel.performKeyEquivalent(with: try #require(event)))
        }
        await open()
        type("what is next?")
        try await press("a", "ф")
        type("never mind")
        #expect(words == "never mind")
        try await press("z", "я")
        #expect(words == "what is next?")
        try await press("Z", "Я", [.command, .shift])
        #expect(words == "never mind")
        try await press("z", "я")
        pressReturn()
        #expect(asked == ["what is next?"], "what stands in the field, not what was undone")
    }

    @Test func wordsLeftInTheFieldAreThereTheNextTime() async {
        await open()
        type("half a quest")
        await close()
        await open()
        type("ion")
        #expect(words == "half a question")
    }

    /// With a double click on the bar the chat closes and opens before the field has faded out: it is the same field.
    @Test(arguments: [true, false]) func theChatDoesNotFoldOverWords(_ inOneBreath: Bool) async {
        await open()
        type("half a question that takes a while to write")
        if inOneBreath {
            island.handle(.tapBar)
            #expect(await eventually { controller.model.snapshot.chat == nil })
        } else {
            await close()
        }
        await open()
        // Meanwhile a question asked by voice is answered.
        island.chatReplyBegan()
        island.chatReply(appending: "Yes.")
        island.chatReplyEnded()
        clock.now += 60
        island.tick()
        #expect(island.snapshot.chat?.reply == "Yes." && words == "half a question that takes a while to write")
        // The words gone, it does.
        field?.currentEditor()?.selectAll(nil)
        field?.currentEditor()?.delete(nil)
        #expect(told.last == .typing(false))
        clock.now += 60
        island.tick()
        #expect(island.snapshot.chat?.reply == "")
    }

    /// Words left from before are not typing: the voice question being asked goes on.
    @Test func wordsLeftInTheFieldDoNotCutTheUserShort() async {
        await open()
        type("half a question")
        await close()
        island.chatListening(true)
        await open()
        #expect(island.snapshot.chat?.listening == true && words == "half a question")
    }

    @Test func hiddenAndShownAgainTheWordsAreWrittenOn() async {
        await open()
        type("half a quest")
        controller.hide()
        #expect(field == nil && !panel.isKeyWindow)
        controller.show()
        #expect(panel.isKeyWindow)
        #expect(await eventually { field?.currentEditor() != nil })
        type("ion")
        #expect(words == "half a question")
    }

    /// Nobody is typing into an island that is hidden: the chat may fold there. Not once he is back.
    @Test func whileHiddenNobodyIsTyping() async {
        await open()
        type("half a question")
        island.chatNotice("I didn't catch that.")
        controller.hide()
        controller.show()
        clock.now += 60
        island.tick()
        #expect(island.snapshot.chat?.notice != nil)
        controller.hide()
        clock.now += 60
        island.tick()
        #expect(island.snapshot.chat != nil && island.snapshot.chat?.notice == nil)
    }

    /// The views are built anew in the other language.
    @Test func aChangeOfLanguageLeavesTheWordsAlone() async {
        await open()
        type("half a quest")
        let before = field
        controller.model.ctx.language = L10n.language == .en ? .ru : .en
        #expect(await eventually { field !== before && field?.currentEditor() != nil })
        type("ion")
        #expect(words == "half a question")
    }

    /// The island hears of the first key; and while he listens of any, as whoever types does not want to be listened to.
    @Test func theIslandHearsThatSomeoneTypes() async {
        await open()
        type("half a quest")
        type("ion")
        #expect(told == [.typing(true)])
        island.chatListening(true)
        type("?")
        #expect(told == [.typing(true), .typing(true)])
    }
}
