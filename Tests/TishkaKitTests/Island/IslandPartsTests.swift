import AppKit
import AVFoundation
import Foundation
import Testing
import TishkaCore
@testable import TishkaKit

@Suite struct IslandThemeTests {
    @Test(arguments: [(335.0, 0xDD3C7F), (162.5, 0x3CDDAE), (245.0, 0x493CDD), (310.0, 0xDD3CC2), (0.0, 0xDD3C3C), (360.0, 0xDD3C3C), (-50.0, 0xDD3CC2)])
    func aProjectColourIsHSL70And55(hue: Double, hex: Int) {
        let colour = Ink.project(hue: hue)
        let got = (Int((colour.r * 255).rounded()) << 16) | (Int((colour.g * 255).rounded()) << 8) | Int((colour.b * 255).rounded())
        #expect(got == hex, "hue \(hue): #\(String(got, radix: 16))")
    }

    @Test func everyIconNamesASymbolThisSystemHas() {
        let names = LineIcon.allCases.compactMap(\.symbol) + TileIcon.allCases.map(\.symbol)
        for name in names {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "no symbol named \(name)")
        }
        #expect(LineIcon.dot.symbol == nil)   // drawn as a dot, not a glyph
    }

    @Test func increaseContrastMovesGreysTowardsWhite() {
        #expect(Ink(strong: true) != Ink())
        #expect(Tint.allCases.count == 10)   // a new tint needs a colour in `Ink.color`
    }
}

@Suite struct ChimeTests {
    @Test(arguments: [(Chime.needsYou, 0.37), (.done, 0.48), (.failed, 0.37)])
    func lengthAndLoudness(chime: Chime, seconds: Double) {
        let samples = ChimeSynth.samples(chime)
        #expect(abs(ChimeSynth.duration(chime) - seconds) < 1e-9)
        #expect(samples.count == Int((seconds * 44_100).rounded()))
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.13 && peak < 0.16, "peak \(peak)")
        // It starts and ends in silence: no click.
        #expect(samples.prefix(8).allSatisfy { abs($0) < 0.001 })
        #expect(samples.suffix(8).allSatisfy { abs($0) < 0.001 })
    }

    @Test func theEnvelopeRisesFastAndFadesSlowly() {
        #expect(ChimeSynth.gain(at: -0.001) == 0)
        #expect(abs(ChimeSynth.gain(at: 0) - 0.0001) < 1e-9)
        #expect(abs(ChimeSynth.gain(at: 0.01) - 0.15) < 1e-9)
        #expect(abs(ChimeSynth.gain(at: 0.2499) - 0.0001) < 1e-5)
        #expect(ChimeSynth.gain(at: 0.255) == 0.0001)
        #expect(ChimeSynth.gain(at: 0.26) == 0)
        let rising = stride(from: 0.0, to: 0.01, by: 0.001).map(ChimeSynth.gain)
        let falling = stride(from: 0.01, to: 0.25, by: 0.01).map(ChimeSynth.gain)
        #expect(rising == rising.sorted() && falling == falling.sorted(by: >))
        // Exponential, as in the recipe: half way through the fade it is the geometric mean, far below the arithmetic one.
        #expect(abs(ChimeSynth.gain(at: 0.13) - (0.15 * 0.0001).squareRoot()) < 1e-6)
    }

    @Test func theNotesAreTheOnesInTheRecipe() {
        #expect(ChimeSynth.notes(.needsYou) == [880, 1175])
        #expect(ChimeSynth.notes(.done) == [660, 880, 1320])
        #expect(ChimeSynth.notes(.failed) == [330, 247])
        // Before the second note starts only the first sounds: count its zero crossings.
        for chime in Chime.allCases {
            let alone = ChimeSynth.samples(chime).prefix(Int(0.11 * 44_100))
            let crossings = zip(alone, alone.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            let expected = 2 * ChimeSynth.notes(chime)[0] * 0.11
            #expect(abs(Double(crossings) - expected) <= 2, "\(chime): \(crossings) crossings, expected about \(expected)")
        }
    }

    @Test func buffersHoldTheSamples() throws {
        for chime in Chime.allCases {
            let buffer = try #require(ChimeSynth.buffer(chime))
            let samples = ChimeSynth.samples(chime)
            #expect(Int(buffer.frameLength) == samples.count)
            #expect(buffer.format.sampleRate == 44_100 && buffer.format.channelCount == 1)
            let data = try #require(buffer.floatChannelData)
            #expect(data[0][samples.count / 3] == samples[samples.count / 3])
        }
    }
}

@Suite struct MirrorTests {
    @Test func theCameraIsOpenedOnlyWithAUsageStringAndPermission() {
        #expect(MirrorAvailability.check(hasUsageString: true, status: .authorized) == .ready)
        for status in [AVAuthorizationStatus.notDetermined, .denied, .restricted] {
            #expect(MirrorAvailability.check(hasUsageString: true, status: status) == .notAllowed)
        }
        // Without the string the answer does not depend on the status, which is then never asked for.
        #expect(MirrorAvailability.check(hasUsageString: false, status: .authorized) == .needsBundle)
    }

    @Test func aBareBinaryNeedsTheBundle() {
        // The test runner has no NSCameraUsageDescription, like `swift run tishka`.
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") == nil)
        #expect(MirrorAvailability.current == .needsBundle)
    }
}

@Suite struct MascotScheduleTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)

    private func entries(_ stillFor: @escaping (Date) -> TimeInterval) -> [TimeInterval] {
        Array(MascotSchedule.Entries(due: start, stillFor: stillFor, now: { self.start }).prefix(100)).map { $0.timeIntervalSince(start) }
    }

    @Test func aSettledMascotIsDrawnOnce() {
        #expect(entries { _ in .infinity } == [0])
    }

    @Test func itDrawsWhileHeMovesThenSleepsUntilTheNextChange() {
        // Moving for the first three frames, then still until 5.1 s, then settled for good.
        let times = entries { date in
            let time = date.timeIntervalSince(self.start)
            return time < 0.09 ? 0 : time < 5 ? 5.1 - time : .infinity
        }
        #expect(times.count == 5)
        for (got, want) in zip(times, [0, 1.0 / 30, 2.0 / 30, 3.0 / 30, 5.1]) { #expect(abs(got - want) < 1e-9) }
    }

    @Test func afterAGapItCarriesOnFromNowInsteadOfReplayingIt() {
        nonisolated(unsafe) var clock = start
        var entries = MascotSchedule.Entries(due: start, stillFor: { _ in 0 }, now: { clock })
        #expect(entries.next() == start)
        clock = start.addingTimeInterval(3600)   // the Mac slept
        #expect(entries.next() == clock)
        #expect(entries.next() == clock.addingTimeInterval(MascotSchedule.frame))
    }

    @Test func aHiddenMascotIsDrawnOnceWhateverHeIsDoing() {
        let input = MascotInput(mood: .working, previous: .idle, moodSince: start, stirredAt: start)
        #expect(Array(MascotSchedule(input: input, running: false).entries(from: start, mode: .normal).prefix(5)).count == 1)
    }

    @Test func theScheduleStartsOverOnlyWhenWhatHeDoesChanges() {
        // The timeline compares schedules to decide whether to start over.
        let input = MascotInput(mood: .working, previous: .idle, moodSince: start, stirredAt: start)
        var stirred = input
        stirred.stirredAt = start.addingTimeInterval(1)
        #expect(MascotSchedule(input: input) == MascotSchedule(input: input))
        #expect(MascotSchedule(input: input) != MascotSchedule(input: stirred))
        #expect(MascotSchedule(input: input) != MascotSchedule(input: input, running: false))
    }

    @Test func theInputBecomesTheMascotsFrame() {
        let since = Date(timeIntervalSinceReferenceDate: 500), stirred = Date(timeIntervalSinceReferenceDate: 600)
        let input = MascotInput(mood: .working, previous: .idle, moodSince: since, stirredAt: stirred, reducedMotion: true)
        let frame = input.frame(at: Date(timeIntervalSinceReferenceDate: 700))
        #expect(frame == MascotFrame(time: 700, mood: .working, moodStart: 500, previous: .idle, stirred: 600, speaking: false, reducedMotion: true))
    }
}

@Suite struct SmallRuleTests {
    @Test func theCountdownIsTheShareOfTimeLeft() {
        #expect(CountdownBar.fraction(left: 60, of: 120) == 0.5)
        #expect(CountdownBar.fraction(left: 200, of: 120) == 1)
        #expect(CountdownBar.fraction(left: -3, of: 120) == 0)
        #expect(CountdownBar.fraction(left: 10, of: 0) == 0)
    }

    @Test func aChatMessageIsTrimmedAndCapped() {
        #expect(ChatField.message("  hello \n") == "hello")
        #expect(ChatField.message(" \n\t ") == nil)
        #expect(ChatField.message("") == nil)
        // Capped by character, so a flag or an accented letter is never cut in half.
        let long = String(repeating: "🇺🇦é", count: 3000)
        let sent = ChatField.message(long)
        #expect(sent?.count == ChatField.limit)
        #expect(sent.map { long.hasPrefix($0) } == true)
    }

    @Test func editingShortcutsMapToTheirActions() {
        #expect(IslandPanel.editAction("c", .command) == #selector(NSText.copy(_:)))
        #expect(IslandPanel.editAction("V", [.command, .capsLock]) == #selector(NSText.paste(_:)))
        #expect(IslandPanel.editAction("x", .command) == #selector(NSText.cut(_:)))
        #expect(IslandPanel.editAction("a", .command) == #selector(NSText.selectAll(_:)))
        #expect(IslandPanel.editAction("z", .command) == Selector(("undo:")))
        #expect(IslandPanel.editAction("z", [.command, .shift]) == Selector(("redo:")))
        #expect(IslandPanel.editAction("c", [.command, .option]) == nil)
        #expect(IslandPanel.editAction("c", []) == nil)
        #expect(IslandPanel.editAction(nil, .command) == nil)
    }
}
