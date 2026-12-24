import Foundation
import Testing
@testable import TishkaCore

@Suite struct EndpointerTests {
    /// Feeds stretches of one loudness, each rounded to whole 64 ms frames as the reference's
    /// tests do; returns the time at which it said "done", if it did.
    private func run(_ stretches: [(ms: Double, rms: Double)], _ endpointer: Endpointer = Endpointer()) -> (doneAt: Double?, spoke: Bool) {
        var endpointer = endpointer, frames = 0.0, spoke = false
        for stretch in stretches {
            for _ in 0..<Int((stretch.ms / Endpointer.frameMs).rounded()) {
                frames += 1
                let decision = endpointer.feed(rms: stretch.rms)
                spoke = decision.spoke
                if decision.done { return (frames * Endpointer.frameMs, spoke) }
            }
        }
        return (nil, spoke)
    }

    @Test func aFrameIs64Milliseconds() {
        #expect(Endpointer.frameMs == 64)
    }

    @Test func endsOneSecondAfterSpeechStops() {
        let result = run([(500, 0.002), (1500, 0.08), (5000, 0.002)])
        #expect(result.spoke)
        #expect(result.doneAt == 3008)   // 2048 ms of room and speech, then 15 quiet frames
    }

    @Test func aFanFromTheStartIsCalibratedAway() {
        // Steady noise above the fixed floor: it is the room, and speech over it still ends the recording.
        let result = run([(1000, 0.03), (1500, 0.2), (5000, 0.03)])
        #expect(result.spoke)
        #expect(result.doneAt == 3520)
    }

    @Test func silenceGivesUpAfterSixSeconds() {
        let result = run([(7000, 0.002)])
        #expect(!result.spoke)
        #expect(result.doneAt == 6016)
    }

    @Test func aShortBurstIsNotSpeech() {
        // 128 ms of noise is a cough or a door, not a question.
        let result = run([(1000, 0.002), (128, 0.2), (7000, 0.002)])
        #expect(!result.spoke)
        #expect(result.doneAt == 6016)
    }

    @Test func burstsAddUpToSpeech() {
        // Talking time is cumulative: two short words with a gap between them count together.
        let result = run([(500, 0.002), (128, 0.2), (300, 0.002), (128, 0.2), (3000, 0.002)])
        #expect(result.spoke)
        #expect(result.doneAt != nil)
    }

    @Test func aClickDuringCalibrationOnlyDelaysHearing() {
        // The click sets the room's level far too high; it falls back within a few quiet frames.
        var endpointer = Endpointer()
        _ = endpointer.feed(rms: 0.002)
        _ = endpointer.feed(rms: 0.05)
        _ = endpointer.feed(rms: 0.002)
        #expect(endpointer.noise == 0.05)
        var rightAfter = endpointer
        #expect(!rightAfter.feed(rms: 0.1).speech)   // 0.1 is under three times the click
        for _ in 0..<9 { _ = endpointer.feed(rms: 0.002) }
        #expect(endpointer.noise * 3 < 0.012)        // the fixed floor governs again
        #expect(endpointer.feed(rms: 0.02).speech)
    }

    @Test func noiseThatStartsLaterCountsAsSpeechUntilTheCap() {
        // A known limit of the reference's detector, kept: the cap is what ends it.
        let result = run([(500, 0.002), (70_000, 0.2)])
        #expect(result.spoke)
        #expect(result.doneAt == 60_032)
    }

    @Test func theRoomIsTrackedOnlyWhileNobodyTalks() {
        var endpointer = Endpointer()
        for _ in 0..<3 { _ = endpointer.feed(rms: 0.01) }
        _ = endpointer.feed(rms: 0.5)                 // speech: the level stays
        #expect(endpointer.noise == 0.01)
        _ = endpointer.feed(rms: 0.02)                // louder room: 5 % of the way up
        #expect(abs(endpointer.noise - 0.0105) < 1e-12)
        _ = endpointer.feed(rms: 0.0005)              // quieter room: 30 % of the way down
        #expect(abs(endpointer.noise - 0.0075) < 1e-12)
    }

    @Test func bothThresholdsAreAdjustable() {
        // A raw microphone is quieter than the processed audio the defaults were tuned on.
        let quietMic = Endpointer(thresholds: .init(minSpeech: 0.004, overNoise: 2))
        #expect(run([(500, 0.001), (1000, 0.006), (3000, 0.001)], quietMic).spoke)
        #expect(!run([(500, 0.001), (1000, 0.006), (3000, 0.001)]).spoke)

        let fromEnvironment = Endpointer.Thresholds(environment: ["TISHKA_VOICE_MIN_SPEECH": "0.02", "TISHKA_VOICE_OVER_NOISE": "4.5"])
        #expect(fromEnvironment == .init(minSpeech: 0.02, overNoise: 4.5))
        #expect(Endpointer.Thresholds(environment: ["TISHKA_VOICE_MIN_SPEECH": "loud", "TISHKA_VOICE_OVER_NOISE": "-1"]) == .init())
    }

    @Test func aRoomAlreadyMeasuredIsNotMeasuredAgain() {
        // On a microphone that stayed open, the first word must not be taken for the room.
        var carried = Endpointer(noise: 0.002)
        #expect(carried.feed(rms: 0.2).speech)
        var fresh = Endpointer()
        #expect(!fresh.feed(rms: 0.2).speech)
    }

    @Test func loudnessOfAFrame() {
        #expect(Endpointer.rms([]) == 0)
        #expect(Endpointer.rms([0.5, -0.5, 0.5, -0.5]) == 0.5)
        #expect(Endpointer.level(rms: 0.05) == 0.5)
        #expect(Endpointer.level(rms: 0.4) == 1)
    }
}

@Suite struct TakeTests {
    private func feed(_ take: inout Take<Int>, _ count: Int, rms: Double, from start: Int = 0) -> (transcribed: [Int], endedAt: Int?) {
        var transcribed: [Int] = []
        for index in start..<(start + count) {
            let step = take.feed(index, rms: rms)
            transcribed += step.transcribe
            if step.ended { return (transcribed, index) }
        }
        return (transcribed, nil)
    }

    @Test func theRoomsLevelIsHandedOnOnlyOnceItIsMeasured() {
        var take = Take<Int>(mode: .auto, feed: .all)
        _ = feed(&take, 3, rms: 0.03)
        #expect(take.noise == nil)
        _ = feed(&take, 1, rms: 0.03, from: 3)
        #expect(take.noise == 0.03)
        #expect(Take<Int>(mode: .auto, feed: .all, endpointer: Endpointer(noise: 0.03)).noise == 0.03)
    }

    @Test func aQuestionIsTranscribedFromItsFirstFrame() {
        var take = Take<Int>(mode: .auto, feed: .all)
        let quiet = feed(&take, 10, rms: 0.002)
        #expect(quiet.transcribed == Array(0..<10))
        #expect(!take.spoke)
    }

    @Test func aHeldTakeIgnoresPausesAndEndsOnlyAtTheCap() {
        var take = Take<Int>(mode: .held, feed: .all)
        _ = feed(&take, 5, rms: 0.002)
        _ = feed(&take, 10, rms: 0.2, from: 5)
        #expect(take.spoke)
        let long = feed(&take, 2000, rms: 0.002, from: 15)   // far more than a second of pause
        #expect(long.endedAt == 937)                          // frame 938: 60 s
    }

    @Test func aHeldTakeWithNothingSaidDoesNotGiveUpEither() {
        var take = Take<Int>(mode: .held, feed: .all)
        #expect(feed(&take, 200, rms: 0.002).endedAt == nil)   // 12.8 s of nothing
        #expect(!take.spoke)
    }

    @Test func handsFreeTranscribesNothingUntilSomebodyTalks() {
        var take = Take<Int>(mode: .auto, feed: .fromSpeech, endpointer: Endpointer(noise: 0.002))
        #expect(feed(&take, 30, rms: 0.002).transcribed.isEmpty)
        #expect(!take.transcribing)
        // The first sound brings the half second before it along, so no first syllable is lost.
        let step = take.feed(30, rms: 0.2)
        #expect(step.transcribe == Array(22...30))
        #expect(take.transcribing)
        #expect(take.feed(31, rms: 0.002).transcribe == [31])   // then everything, pauses included
    }

    @Test func itReportsTheLevelOfEveryFrame() {
        var take = Take<Int>(mode: .auto, feed: .all)
        #expect(take.feed(0, rms: 0.05).level == 0.5)
        #expect(take.feed(1, rms: 0.5).level == 1)
    }
}

@Suite struct FramerTests {
    @Test func piecesOfAnySizeBecomeFramesOfOne() {
        var framer = Framer(size: 4)
        #expect(framer.add([1, 2, 3]).isEmpty)
        #expect(framer.add([4, 5]) == [[1, 2, 3, 4]])
        #expect(framer.add([6, 7, 8, 9, 10, 11, 12, 13]) == [[5, 6, 7, 8], [9, 10, 11, 12]])
        #expect(framer.add([]).isEmpty)
        #expect(framer.add([14, 15, 16]) == [[13, 14, 15, 16]])
    }

    @Test func theDefaultIsTheEndpointersFrame() {
        var framer = Framer()
        let frames = framer.add([Float](repeating: 0.5, count: 16_000))   // one second
        #expect(frames.count == 15)
        #expect(frames.filter { $0.count != 1024 }.isEmpty)
    }
}
