import AppKit
import Carbon.HIToolbox
import Testing
import TishkaCore
@testable import TishkaKit

@MainActor @Suite struct HotKeysTests {
    /// Stands in for the system: gives a key out unless told to refuse it, and remembers who holds what.
    /// With it no test takes a real key away from whoever is typing on this Mac.
    @MainActor final class FakeSystem {
        struct Holding: Equatable { var key: HotKey; var id: UInt32; var exclusive: Bool }
        var refuse: Set<HotKey> = []
        /// What macOS itself does something with.
        var used: Set<HotKey> = []
        var held: [Int: Holding] = [:]
        var asked = 0

        var system: HotKeys.System {
            HotKeys.System(
                register: { [self] key, id, exclusive in
                    asked += 1
                    guard !refuse.contains(key) else { return nil }
                    let handle = (held.keys.max() ?? 0) + 1
                    held[handle] = Holding(key: key, id: id, exclusive: exclusive)
                    return OpaquePointer(bitPattern: handle)
                },
                unregister: { [self] ref in held[Int(bitPattern: ref)] = nil },
                uses: { [self] in used.contains($0) })
        }
        func id(of key: HotKey) -> UInt32? { held.values.first { $0.key == key }?.id }
        var keys: Set<HotKey> { Set(held.values.map(\.key)) }
    }

    @Test func theKeyCodesAreTheOnesTheSpecNames() {
        // Carbon's numbers: Space 49, M 46, Return 36, Enter on the number pad 76, Esc 53; cmd 256, shift 512, option 2048.
        #expect(HotKey.handsFree.keyCode == 49 && HotKey.handsFree.carbonModifiers == 256 + 512)
        #expect(HotKey.chat.keyCode == 49 && HotKey.chat.carbonModifiers == 4096 && HotKey.chatToo.keyCode == 49 && HotKey.chatToo.carbonModifiers == 2048 + 512)
        #expect(HotKey.micMute.keyCode == 46 && HotKey.micMute.carbonModifiers == 2048 + 512)
        #expect(HotKey.allow.keyCode == 36 && HotKey.allow.carbonModifiers == 256)
        #expect(HotKey.allowKeypad.keyCode == 76 && HotKey.allowKeypad.carbonModifiers == 256)
        #expect(HotKey.cancel.keyCode == 53 && HotKey.cancel.carbonModifiers == 256)
        #expect(HotKey(.q, [.control]).carbonModifiers == 4096)
    }

    @Test func theMenuShowsTheSameCombination() {
        #expect(HotKey.handsFree.menuKey == " " && HotKey.handsFree.menuModifiers == [.shift, .command])
        #expect(HotKey.micMute.menuKey == "m" && HotKey.micMute.menuModifiers == [.option, .shift])
        #expect(HotKey.quit.menuKey == "q" && HotKey.quit.menuModifiers == [.command])
        #expect(HotKey.allow.menuKey == "\r" && HotKey.cancel.menuKey == "\u{1B}")
    }

    /// ⌃Space switches the input source where there are two: with both, he would come up with every change of language.
    @Test func whatMacOSUsesIsLeftToIt() {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        fake.used = [.chat]
        keys.registerIfFree(.chat) {}
        #expect(fake.keys.isEmpty && keys.refused == [.chat])
        fake.used = []
        keys.registerIfFree(.chat) {}
        keys.registerIfFree(.chat) {}
        #expect(fake.keys == [.chat] && fake.held.count == 1 && keys.refused.isEmpty)
        fake.used = [.chat]
        keys.registerIfFree(.chat) {}
        #expect(fake.keys.isEmpty && keys.refused == [.chat])
    }

    @Test func aPressRunsTheHandlerOfThatKeyUntilItIsGivenBack() throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        var presses: [String] = []
        #expect(keys.register(.handsFree) { presses.append("talk") })
        #expect(keys.register(.micMute) { presses.append("mic") })
        #expect(fake.keys == [.handsFree, .micMute])

        let talk = try #require(fake.id(of: .handsFree)), mic = try #require(fake.id(of: .micMute))
        HotKeys.fire(mic); HotKeys.fire(talk); HotKeys.fire(mic)
        #expect(presses == ["mic", "talk", "mic"])

        keys.unregister(.micMute)
        HotKeys.fire(mic)
        #expect(presses == ["mic", "talk", "mic"])
        #expect(fake.keys == [.handsFree])
        keys.unregisterAll()
        #expect(fake.keys.isEmpty)
    }

    @Test func registeringAKeyWeAlreadyHoldOnlyChangesItsHandler() throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        var presses: [String] = []
        keys.register(.handsFree) { presses.append("old") }
        #expect(keys.register(.handsFree) { presses.append("new") })
        #expect(fake.asked == 1)   // the system refuses a second registration of the same key by one app
        HotKeys.fire(try #require(fake.id(of: .handsFree)))
        #expect(presses == ["new"])
        keys.unregisterAll()
    }

    @Test func aKeyTheSystemRefusesIsReportedAndRememberedUntilItIsOurs() {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        fake.refuse = [.micMute]
        #expect(keys.register(.micMute) {} == false)
        #expect(keys.register(.handsFree) {} == true)
        #expect(keys.refused == [.micMute])
        #expect(fake.keys == [.handsFree])

        fake.refuse = []
        #expect(keys.register(.micMute) {} == true)
        #expect(keys.refused.isEmpty)
        keys.unregisterAll()
    }

    @Test func theConfirmKeysAreHeldExclusivelyAndAnswerAllowOrCancel() throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        var answers: [Bool] = []
        #expect(keys.holdConfirmKeys(true) { answers.append($0) })
        #expect(fake.keys == [.allow, .allowKeypad, .cancel])
        #expect(fake.held.values.map(\.exclusive) == [true, true, true])   // one press must not also fire some other app's hot key

        HotKeys.fire(try #require(fake.id(of: .allow)))
        HotKeys.fire(try #require(fake.id(of: .cancel)))
        HotKeys.fire(try #require(fake.id(of: .allowKeypad)))
        #expect(answers == [true, false, true])

        keys.holdConfirmKeys(false)
        #expect(fake.keys.isEmpty)
    }

    @Test func aStandingKeyIsShared() {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        keys.register(.handsFree) {}
        #expect(fake.held.values.map(\.exclusive) == [false])   // ⇧⌘Space is shared: we do not take it from an app that had it first
        keys.unregisterAll()
    }

    @Test func aRefusedConfirmKeyIsReportedSoTheButtonsCanCarryOn() {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        fake.refuse = [.cancel]
        #expect(keys.holdConfirmKeys(true) { _ in } == false)
        #expect(fake.keys == [.allow, .allowKeypad])
        keys.holdConfirmKeys(false)
        #expect(fake.keys.isEmpty)
        #expect(keys.refused.isEmpty)   // nobody wants the key any more: nothing to report
    }

    @Test func theConfirmKeysGoBackByThemselvesWhenNobodyReleasesThem() async throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        keys.register(.handsFree) {}
        keys.holdConfirmKeys(true, limit: 0.05) { _ in }
        #expect(fake.keys == [.handsFree, .allow, .allowKeypad, .cancel])

        for _ in 0..<200 where fake.keys.count > 1 { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fake.keys == [.handsFree])   // only the confirm keys: the standing one stays
        keys.unregisterAll()
    }

    @Test func releasingInTimeCancelsTheLimit() async throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        keys.holdConfirmKeys(true, limit: 0.05) { _ in }
        keys.holdConfirmKeys(false)
        keys.holdConfirmKeys(true, limit: 60) { _ in }   // the next confirm: the first one's limit must not end it
        try await Task.sleep(for: .milliseconds(200))
        #expect(fake.keys == [.allow, .allowKeypad, .cancel])
        keys.unregisterAll()
    }

    @Test func holdingAgainChangesWhoIsToldButNotHowLongTheKeysMayStayTaken() async throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        defer { keys.unregisterAll() }
        var answers: [String] = []
        keys.holdConfirmKeys(true, limit: 0.05) { _ in answers.append("first") }
        keys.holdConfirmKeys(true, limit: 60) { _ in answers.append("second") }   // the same question, said again
        #expect(fake.asked == 3)   // the system is not asked twice for a key we hold

        HotKeys.fire(try #require(fake.id(of: .allow)))
        #expect(answers == ["second"])

        // The first limit still stands: a caller that keeps saying "hold" must not keep ⌘↩ from every app for ever.
        for _ in 0..<200 where !fake.keys.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fake.keys.isEmpty)
    }

    @Test func onceTheLimitHasTakenTheKeysBackTheyAreRefusedUntilSomebodyLetsGo() async throws {
        let fake = FakeSystem(), keys = HotKeys(system: fake.system)
        defer { keys.unregisterAll() }
        keys.holdConfirmKeys(true, limit: 0.05) { _ in }
        for _ in 0..<200 where !fake.keys.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
        #expect(fake.keys.isEmpty)

        // A caller that says "hold" on every refresh of a question it never ends: without this the limit would only be a blink.
        #expect(keys.holdConfirmKeys(true) { _ in } == false)
        #expect(fake.keys.isEmpty)

        keys.holdConfirmKeys(false)   // the question is over; the next one gets its keys
        #expect(keys.holdConfirmKeys(true) { _ in })
        #expect(fake.keys == [.allow, .allowKeypad, .cancel])
    }

    /// Carbon's own path from "a hot key was pressed" to the handler, without a key being pressed: the event
    /// Carbon would deliver is handed to this process's dispatcher directly. Nothing is posted to the system
    /// and no other app can see it. What stays untested is the window server noticing a real key.
    @Test(.enabled(if: CGSessionCopyCurrentDictionary() != nil, "needs a window server session"))
    func aPressReportedByCarbonRunsTheHandlerOnce() async throws {
        var id: UInt32 = 0
        let carbon = HotKeys.System.carbon
        let keys = HotKeys(system: HotKeys.System(register: { key, assigned, exclusive in
            id = assigned
            return carbon.register(key, assigned, exclusive)
        }, unregister: carbon.unregister))
        defer { keys.unregisterAll() }
        var presses = 0
        #expect(keys.register(HotKey(.escape, [.control, .option, .shift, .command])) { presses += 1 })

        func report(signature: OSType, id: UInt32) {
            var event: EventRef?
            CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, 0, &event)
            var pressed = EventHotKeyID(signature: signature, id: id)
            SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              MemoryLayout<EventHotKeyID>.size, &pressed)
            SendEventToEventTarget(event, GetEventDispatcherTarget())
            ReleaseEvent(event)
        }
        report(signature: 0x4F54_4852, id: id)                        // somebody else's hot key with our number
        report(signature: HotKeys.System.signature, id: id &+ 1000)   // ours, but a number nobody holds
        report(signature: HotKeys.System.signature, id: id)
        for _ in 0..<200 where presses == 0 { try await Task.sleep(for: .milliseconds(10)) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(presses == 1)
    }

    /// The real thing, once, with a chord nobody presses and held for a moment: Carbon gives a
    /// combination to one registration in a process, refuses the second, and gives it again once it is free.
    @Test(.enabled(if: CGSessionCopyCurrentDictionary() != nil, "needs a window server session"))
    func carbonGivesAKeyOnceAndTakesItBack() {
        let chord = HotKey(.keypadEnter, [.control, .option, .shift, .command])
        let first = HotKeys(), second = HotKeys()
        defer { first.unregisterAll(); second.unregisterAll() }

        #expect(first.register(chord) {})
        #expect(second.register(chord) {} == false)
        #expect(second.refused == [chord])
        first.unregister(chord)
        #expect(second.register(chord) {})
        #expect(second.refused.isEmpty)
    }
}
