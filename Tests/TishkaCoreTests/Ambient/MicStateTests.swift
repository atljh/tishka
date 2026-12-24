import Foundation
import Testing
@testable import TishkaCore

@Suite struct MicStateTests {
    @Test func stateComesFromTheSwitchOrALevelOfZero() {
        #expect(MicReading(muted: false, level: 0.5).state == .on)
        #expect(MicReading(muted: true, level: 0.5).state == .muted)
        #expect(MicReading(muted: false, level: 0).state == .muted, "turned all the way down, as other apps mute it")
        #expect(MicReading(muted: nil, level: 0.8).state == .on)
        #expect(MicReading(muted: nil, level: 0).state == .muted)
        #expect(MicReading(muted: true, level: nil).state == .muted)
        #expect(MicReading(muted: nil, level: nil).state == .unavailable)
    }

    @Test func aRealMuteKeepsTheLevel() {
        let mute = MicReading(muted: false, level: 0.5).toggled(savedLevel: nil)
        #expect(mute == MicReading.Change(muted: true, level: nil, remember: nil))
        let unmute = MicReading(muted: true, level: 0.5).toggled(savedLevel: 0.9)
        #expect(unmute == MicReading.Change(muted: false, level: nil, remember: nil))
    }

    @Test func aDeviceWithoutTheSwitchIsTurnedDownAndItsLevelRemembered() {
        let mute = MicReading(muted: nil, level: 0.6).toggled(savedLevel: nil)
        #expect(mute == MicReading.Change(muted: nil, level: 0, remember: 0.6))
        #expect(MicReading(muted: nil, level: 0).toggled(savedLevel: 0.6) == MicReading.Change(muted: nil, level: 0.6, remember: nil))
        #expect(MicReading(muted: nil, level: 0).toggled(savedLevel: nil)?.level == 0.75, "nothing remembered: three quarters")
        #expect(MicReading(muted: nil, level: 0).toggled(savedLevel: 0)?.level == 0.75, "a remembered zero would not unmute")
    }

    @Test func unmutingUndoesBothWaysOfMuting() {
        // Muted by its switch and turned down to zero by another app.
        #expect(MicReading(muted: true, level: 0).toggled(savedLevel: 0.4) == MicReading.Change(muted: false, level: 0.4, remember: nil))
        // The switch is off but the level is zero: only the level needs to come back.
        #expect(MicReading(muted: false, level: 0).toggled(savedLevel: nil) == MicReading.Change(muted: nil, level: 0.75, remember: nil))
    }

    @Test func aDeviceThatCannotBeMutedSaysSo() {
        #expect(MicReading(muted: nil, level: nil).toggled(savedLevel: 0.5) == nil)
    }

    @Test func everyStateHasALineForTheIslandThatFocusDoesNotHold() {
        for state in [MicState.on, .muted, .unavailable] {
            #expect(!state.line.isEmpty)
            #expect(state.event == IslandEvent(session: SessionID.ambient, text: state.event.text, icon: .mic))
            #expect(state.event.mood == nil, "a notice changes no mood and plays no chime")
        }
        #expect(Set([MicState.on, .muted, .unavailable].map(\.line)).count == 3)
    }
}
