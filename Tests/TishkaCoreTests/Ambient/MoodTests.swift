import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct AmbientMoodTests {
    @Test func theMostPressingThingWins() {
        func mood(away: Bool = false, lowBattery: Bool = false, hot: Bool = false, focus: Bool = false, music: Bool = false) -> AmbientMood {
            AmbientEngine.mood(away: away, lowBattery: lowBattery, hot: hot, focus: focus, music: music)
        }
        #expect(mood() == .idle)
        #expect(mood(music: true) == .music)
        #expect(mood(focus: true, music: true) == .focus)
        #expect(mood(hot: true, focus: true) == .hot)
        #expect(mood(lowBattery: true, hot: true) == .battery)
        #expect(mood(away: true, lowBattery: true) == .away)
    }

    @Test func theEngineReadsItsMoodFromWhatItKnowsRightNow() {
        let rig = AmbientRig(AmbientRig.quiet { $0.music = true; $0.health = true })
        #expect(rig.engine.mood == .idle)

        rig.engine.player(.spotify, Track(player: "Spotify", name: "Song", artist: "Band", playing: true))
        #expect(rig.engine.mood == .music)
        rig.engine.focus(true)
        #expect(rig.engine.mood == .focus)
        rig.hot = true
        #expect(rig.engine.mood == .hot)
        rig.engine.power(PowerReading(percent: 8, onBattery: true))
        #expect(rig.engine.mood == .battery)
        rig.idle = 200
        #expect(rig.engine.mood == .away)
    }

    @Test func hotIsSeriousHeatOrEveryCoreBusy() {
        #expect(AmbientEngine.isHot(thermalSerious: true, load: 0, cores: 8))
        #expect(AmbientEngine.isHot(thermalSerious: false, load: 7.3, cores: 8))
        #expect(!AmbientEngine.isHot(thermalSerious: false, load: 7.2, cores: 8), "exactly nine tenths is not above it")
        #expect(!AmbientEngine.isHot(thermalSerious: false, load: 2, cores: 8))
        #expect(!AmbientEngine.isHot(thermalSerious: false, load: 50, cores: 0), "an unknown core count never divides")
    }

    @Test func hotIsNeverTheMoodWithWarningsOff() {
        let rig = AmbientRig()
        rig.hot = true
        #expect(rig.engine.mood == .idle)
    }
}
