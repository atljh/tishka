import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

/// Read-only: these never change the microphone.
@MainActor @Suite struct InputDeviceTests {
    init() { _ = AmbientSandbox.home }

    @Test func theStateIsTheDefaultInputDevicesOwn() {
        let mic = MicMute(memoryFile: nil, find: InputDevice.find)
        guard let device = InputDevice.find(nil) else {
            #expect(mic.state == .unavailable, "no input device at all")
            return
        }
        let reading = device.reading
        #expect(mic.state == reading.state)
        if let level = reading.level { #expect((0...1).contains(level)) }
        #expect((reading.state == .unavailable) == (reading.muted == nil && reading.level == nil))
        #expect(InputDevice.find(device.id)?.id == device.id, "and it is found again by its id")
    }

    @Test func aDeviceThatDoesNotExistCannotBeMuted() {
        let nothing = InputDevice(device: 0x7FFF_FFF0)
        #expect(nothing.reading == MicReading(muted: nil, level: nil))
        #expect(nothing.reading.state == .unavailable)
        #expect(nothing.reading.toggled(savedLevel: 0.5) == nil)
        #expect(InputDevice.find("no such microphone") == nil)
    }
}

/// With microphones made up for it.
@MainActor @Suite struct MicMuteTests {
    private final class Mic: Microphone {
        let id: String
        var muted: Bool? { didSet { rang = true } }
        var level: Double? { didSet { rang = true } }
        /// It was changed, by whoever, and the system has yet to say so.
        var rang = false, ring: @MainActor () -> Void = {}
        /// It has a switch, and does not obey it; or it does, but does not show it at once.
        var refuses = false, late: MicReading.Change?, isLate = false

        init(_ id: String, muted: Bool? = false, level: Double? = 0.5) { self.id = id; self.muted = muted; self.level = level }

        var reading: MicReading { MicReading(muted: muted, level: level) }
        func apply(_ change: MicReading.Change) {
            if refuses { return }
            if isLate { late = change } else { take(change) }
        }
        func take(_ change: MicReading.Change) { muted = change.muted ?? muted; level = change.level ?? level }
        func arrive() { late.map(take); late = nil }
        func watch(_ ring: @escaping @MainActor () -> Void) { self.ring = ring }
    }

    /// The microphones that are plugged in, the one in use first, and what the island was told.
    @MainActor private final class Desk {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-mic-\(UUID().uuidString)/ambient.json")
        var mics: [Mic]
        var said: [MicState] = []
        private(set) var mute: MicMute!

        init(_ mics: Mic...) { self.mics = mics; launch() }
        deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        /// Quit, and started again: with these plugged in, if any are named.
        func launch(_ mics: Mic...) {
            rings()
            if !mics.isEmpty { self.mics = mics }
            mute = MicMute(memoryFile: file) { [unowned self] id in self.mics.first { id == nil || $0.id == id } }
            mute.onChange = { [unowned self] in said.append(mute.state) }
            mute.start()
            settle()
        }
        /// Another one comes into use. Whatever is not named here is pulled out.
        func use(_ mics: Mic...) { rings(); self.mics = mics; mute.deviceChanged(); settle() }
        /// A second goes by.
        func settle() { rings(); mics.forEach { $0.arrive() }; mute.settled(); mics.forEach { $0.arrive() }; rings() }
        /// The system tells of every change, and never before whoever made it is through.
        func rings() { for mic in mics where mic.rang { mic.rang = false; mic.ring() } }
    }

    private let own = Mic("built-in"), usb = Mic("usb", muted: nil, level: 0.3), airPods = Mic("airpods", muted: nil, level: nil)

    @Test func theShortcutMutesAndUnmutes() {
        let desk = Desk(usb)
        #expect(desk.mute.toggle() == .muted && usb.level == 0)
        #expect(desk.mute.toggle() == .on && usb.level == 0.3, "at the level it had")
        desk.mics = [airPods]
        #expect(desk.mute.toggle() == .unavailable)
        desk.mics = []
        #expect(desk.mute.toggle() == .unavailable && desk.said.isEmpty)
    }

    @Test func mutedBeforeMutedAfter() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        desk.use(usb, own)
        #expect(desk.mute.state == .muted && usb.level == 0 && own.muted == true && desk.said.isEmpty)
        #expect(desk.mute.toggle() == .on)
        #expect(usb.level == 0.3 && own.muted == false, "an app may be using the other one")
        desk.use(own)
        #expect(desk.mute.state == .on && desk.said.isEmpty)
    }

    /// A headset is taken off while he is not muted: the one before must not have stayed off.
    @Test func whatHeMutedAndWasPulledOutIsLiveWhenItReturns() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        desk.use(own)
        #expect(own.muted == true)
        _ = desk.mute.toggle()
        desk.use(usb, own)
        #expect(usb.level == 0.3 && desk.mute.state == .on && desk.said.isEmpty)
    }

    @Test func oneThatCannotBeMutedIsSaid() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        desk.use(airPods, own)
        #expect(desk.said == [.unavailable])
        desk.use(own)
        #expect(own.muted == true && desk.said == [.unavailable, .muted], "back on the one that is still muted")
        desk.use(airPods, own)
        _ = desk.mute.toggle()
        #expect(own.muted == true, "nobody has unmuted that one")
    }

    @Test func aLiveOneNeedsNoWord() {
        let desk = Desk(own)
        desk.use(airPods, own)
        desk.use(usb)
        #expect(desk.said.isEmpty && usb.level == 0.3)
    }

    /// It shows a switch, and nothing happens when it is thrown.
    @Test func oneThatDoesNotObeyIsNotSaidToBeMuted() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        usb.refuses = true
        desk.use(usb)
        #expect(desk.said == [.unavailable] && desk.mute.state == .unavailable)
        usb.level = 0
        #expect(desk.mute.state == .muted, "somebody turned it down")
    }

    @Test func aMuteThatNeverWasDoesNotTravel() {
        let desk = Desk(usb)
        usb.refuses = true
        #expect(desk.mute.toggle() == .unavailable && desk.mute.state == .on)
        desk.mute.settled()
        desk.use(own, usb)
        #expect(own.muted == false && desk.said.isEmpty)
    }

    /// Muted in System Settings, by a key of the keyboard, by another app: muted is muted.
    @Test func whoeverMutedIt() {
        let desk = Desk(own)
        own.muted = true
        desk.use(usb, own)
        #expect(usb.level == 0 && desk.said == [.muted], "nobody has asked him to mute this one, so he says it")
        _ = desk.mute.toggle()
        #expect(own.muted == true, "it was not his to undo")
        _ = desk.mute.toggle()
        usb.level = 0.4
        desk.use(own, usb)
        #expect(own.muted == true && desk.said == [.muted, .on, .muted], "live before, and this one is off")
    }

    @Test func whoeverUnmutedIt() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        own.muted = false
        desk.use(own)
        #expect(own.muted == false && desk.said == [.on], "a ring for nothing does not bring the mute back")
        own.muted = true
        desk.use(usb, own)
        own.muted = false; usb.level = 0.3
        desk.use(own, usb)
        #expect(own.muted == false && desk.said == [.on, .muted, .on])
    }

    /// Another program has a key to hold down while one talks. That is said once, where it ends his own mute.
    @Test func aKeyHeldDownToTalkIsNoNews() {
        let desk = Desk(own)
        func talk(_ times: Int) { for _ in 0..<times { own.muted = false; desk.rings(); own.muted = true; desk.rings() } }
        own.muted = true
        desk.rings()
        talk(3)
        #expect(desk.said.isEmpty)
        _ = desk.mute.toggle()
        _ = desk.mute.toggle()
        talk(3)
        #expect(desk.said == [.on] && desk.mute.state == .muted)
    }

    /// It has a button of its own, and once it is pulled out it no longer tells how that was left.
    @Test func whatHappensOnAHeadsetBeforeItIsPulledOut() {
        let desk = Desk(own), headset = Mic("headset", muted: true)
        desk.use(headset, own)
        headset.muted = false
        desk.use(own)
        #expect(own.muted == false && desk.said == [.muted], "off when it came, live when it went")
        desk.use(headset, own)
        headset.muted = true
        desk.use(own)
        #expect(own.muted == true && desk.said == [.muted, .muted])
    }

    /// Turned down for good, long before he came. Whoever plugs in a headset wants to be heard.
    @Test func oneThatHeOnlyFindsMutedSaysNothingOfTheNext() {
        own.level = 0
        let desk = Desk(own), headset = Mic("headset")
        desk.use(headset, own)
        desk.use(usb, own)
        desk.use(Mic("off", muted: true), own)
        desk.use(headset, own)
        #expect(headset.muted == false && usb.level == 0.3 && own.level == 0 && desk.said == [.on, .muted, .on])
        #expect(AmbientMemory.load(desk.file).mutedMics?.isEmpty != false)
    }

    /// The same, but he saw it happen. That is not for the next launch to know, unless he has a mute of his own to keep up for it.
    @Test func whatAnotherHandDidIsForgottenWithHim() {
        let desk = Desk(own)
        own.level = 0
        desk.launch(usb, own)
        #expect(usb.level == 0.3 && desk.said.isEmpty, "nobody has asked him for anything")
        _ = desk.mute.toggle()
        desk.use(own)          // off already
        own.level = 0.5        // and with that the user is not muted any more
        desk.rings()
        own.level = 0
        desk.use(usb)          // still off, by him
        desk.launch(usb)
        desk.use(Mic("headset"), usb)
        #expect(desk.mute.state == .muted && usb.level == 0)
    }

    /// On a Mac without a microphone of its own there may be none for a while.
    @Test func theMuteOutlivesAPauseWithNone() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        desk.use()
        #expect(desk.mute.state == .unavailable && desk.said.isEmpty, "there is nothing to hear him")
        desk.use(own)
        #expect(own.muted == true && desk.said.isEmpty)
    }

    @Test func aMomentLaterHeLooksAgain() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        desk.mics = [usb]
        desk.mute.deviceChanged()
        #expect(usb.level == 0, "at once")
        usb.level = 0.8   // it sets its own when it is connected
        desk.settle()
        #expect(usb.level == 0 && desk.said.isEmpty)

        let next = Mic("next")
        desk.mics = [next]
        desk.mute.deviceChanged()
        next.muted = false
        desk.use(own, next)   // before that moment is over
        #expect(own.muted == true && next.muted == false && desk.said.isEmpty)
    }

    @Test func aChangeThatTakesAWhileToShow() {
        usb.isLate = true
        let desk = Desk(usb)
        #expect(desk.mute.toggle() == .unavailable, "never said to be muted before it is")
        desk.settle()
        #expect(desk.said == [.muted] && usb.level == 0)
        #expect(desk.mute.toggle() == .muted)
        desk.settle()
        #expect(desk.said == [.muted, .on] && usb.level == 0.3, "at the level it had")
    }

    /// The same, from one to the next and back.
    @Test func whatIsLateIsUnmutedAllTheSame() {
        (own.isLate, usb.isLate) = (true, true)
        let desk = Desk(usb, own)
        _ = desk.mute.toggle()
        desk.settle()
        desk.use(own)
        #expect(own.muted == true)
        _ = desk.mute.toggle()
        desk.settle()
        desk.use(usb, own)
        #expect(own.muted == false && usb.level == 0.3 && desk.mute.state == .on)
    }

    /// An app that has it chosen by name goes on using it.
    @Test func oneThatReturnsBesideTheOtherIsHeardAgain() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        desk.use(own)
        desk.mics = [own, usb]
        desk.mute.rang()
        #expect(usb.level == 0, "not while he is muted")
        desk.mics = [own]
        _ = desk.mute.toggle()
        desk.mics = [own, usb]
        desk.mute.rang()
        #expect(usb.level == 0.3 && desk.said.isEmpty)
    }

    /// He is muted, and presses because this one would not be.
    @Test func aPressThatChangesNothingUnmutesNothing() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        usb.refuses = true
        desk.use(usb, own)
        #expect(desk.mute.toggle() == .unavailable)
        desk.use(own)
        #expect(own.muted == true && desk.said == [.unavailable, .muted])
    }

    /// "Can't mute this mic" was the last he said, and it is no longer so.
    @Test func whatHeAnsweredCountsAsSaid() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        desk.mics = [airPods]
        desk.mute.deviceChanged()
        #expect(desk.mute.toggle() == .unavailable)
        desk.use(usb)
        #expect(usb.level == 0 && desk.said == [.muted])
    }

    // MARK: From one launch to the next

    @Test func theNextLaunchKnowsWhatHeMuted() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        desk.launch()
        #expect(desk.said.isEmpty)
        desk.use(own, usb)
        #expect(own.muted == true)
        #expect(desk.mute.toggle() == .on && usb.level == 0.3)
    }

    /// At login he may well be there before the microphone. With none, with one that cannot be muted, with another one.
    @Test func theNextLaunchKnowsThatHeIsMuted() {
        for others in [[], [airPods], [Mic("another")]] {
            let usb = Mic("usb", muted: nil, level: 0.3), desk = Desk(usb)
            _ = desk.mute.toggle()
            desk.mics = others
            desk.launch()
            #expect(desk.said == others.map { $0 === airPods ? .unavailable : .muted }, "what the user has not seen, he says")
            desk.use(usb)
            #expect(usb.level == 0)
        }
    }

    @Test func theNextLaunchKnowsThatHeIsNot() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        desk.use(own)
        _ = desk.mute.toggle()
        desk.launch(usb, own)
        #expect(usb.level == 0.3 && desk.said == [.on])
    }

    /// By somebody while he was closed, or by itself when it was connected: he cannot tell. Better muted, and said, than live unnoticed.
    @Test func whatWasTurnedUpWhileHeWasClosedIsMutedAgain() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        (usb.level, usb.rang) = (0.5, false)   // and nobody there to hear it ring
        desk.launch()
        #expect(usb.level == 0 && desk.said == [.muted])
    }

    /// It kept the levels, and not whether the user was still muted.
    @Test func theFileOfAVersionBefore() throws {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        try Data(#"{"mutedMics":{"usb":0.3}}"#.utf8).write(to: desk.file)
        desk.launch()
        #expect(usb.level == 0 && desk.mute.toggle() == .on && usb.level == 0.3)
    }
}
