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
        var muted: Bool?, level: Double?
        /// It has a switch, and does not obey it; or it does, but does not show it at once.
        var refuses = false, late: MicReading.Change?, isLate = false

        init(_ id: String, muted: Bool? = false, level: Double? = 0.5) { self.id = id; self.muted = muted; self.level = level }

        var reading: MicReading { MicReading(muted: muted, level: level) }
        func apply(_ change: MicReading.Change) {
            if refuses { return }
            if isLate { late = change } else { take(change) }
        }
        func take(_ change: MicReading.Change) { muted = change.muted ?? muted; level = change.level ?? level }
    }

    /// The microphones that are plugged in, the one in use first, and what the island was told.
    @MainActor private final class Desk {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("tishka-mic-\(UUID().uuidString)/ambient.json")
        var mics: [Mic]
        var said: [MicState] = []
        private(set) var mute: MicMute!

        init(_ mics: Mic...) { self.mics = mics; launch() }
        deinit { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }

        func launch() {
            mute = MicMute(memoryFile: file) { [unowned self] id in mics.first { id == nil || $0.id == id } }
            mute.onChange = { [unowned self] in said.append(mute.state) }
            mute.start()
        }
        /// Another one comes into use. Whatever is not named here is pulled out.
        func use(_ mics: Mic...) { self.mics = mics; mute.deviceChanged(); mute.settled() }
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
        #expect(usb.level == 0 && desk.said.isEmpty)
        _ = desk.mute.toggle()
        #expect(own.muted == true, "it was not his to undo")
        _ = desk.mute.toggle()
        usb.level = 0.4
        desk.use(own, usb)
        #expect(own.muted == true && desk.said == [.muted], "live before, and this one is off")
    }

    @Test func whoeverUnmutedIt() {
        let desk = Desk(own)
        _ = desk.mute.toggle()
        own.muted = false
        desk.use(own)
        #expect(own.muted == false, "a ring for nothing does not bring the mute back")
        own.muted = true
        desk.use(usb, own)
        own.muted = false; usb.level = 0.3
        desk.use(own, usb)
        #expect(own.muted == false && desk.said.isEmpty)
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
        desk.mute.settled()
        #expect(usb.level == 0 && desk.said.isEmpty)
    }

    @Test func aChangeThatTakesAWhileToShow() {
        own.isLate = true
        let desk = Desk(own)
        #expect(desk.mute.toggle() == .unavailable, "never said to be muted before it is")
        own.take(own.late!)
        desk.mute.settled()
        #expect(desk.said == [.muted] && own.muted == true)
        #expect(desk.mute.toggle() == .muted)
        own.take(own.late!)
        desk.mute.settled()
        #expect(desk.said == [.muted, .on] && own.muted == false)
    }

    @Test func theNextLaunchKnowsWhatHeMuted() {
        let desk = Desk(usb)
        _ = desk.mute.toggle()
        desk.launch()
        desk.use(own, usb)
        #expect(own.muted == true)
        #expect(desk.mute.toggle() == .on && usb.level == 0.3)
    }
}
