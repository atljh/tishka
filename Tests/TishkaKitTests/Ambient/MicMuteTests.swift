import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

/// Read-only: these never change the microphone.
@MainActor @Suite struct MicMuteTests {
    init() { _ = AmbientSandbox.home }

    @Test func theStateIsTheDefaultInputDevicesOwn() {
        let mic = MicMute(memoryFile: nil)
        guard let device = InputDevice.current else {
            #expect(mic.state == .unavailable, "no input device at all")
            return
        }
        let reading = device.reading
        #expect(mic.state == reading.state)
        if let level = reading.level { #expect((0...1).contains(level)) }
        #expect((reading.state == .unavailable) == (reading.muted == nil && reading.level == nil))
        #expect(mic.state == mic.state, "asking twice changes nothing")
    }

    @Test func aDeviceThatDoesNotExistCannotBeMuted() {
        let nothing = InputDevice(id: 0x7FFF_FFF0)
        #expect(nothing.reading == MicReading(muted: nil, level: nil))
        #expect(nothing.reading.state == .unavailable)
        #expect(nothing.reading.toggled(savedLevel: 0.5) == nil)
    }
}
