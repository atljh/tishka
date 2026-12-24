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

    @Test func aClickWhileTheRoomIsMeasuredChangesNothing() {
        var endpointer = Endpointer()
        for rms in [0.002, 0.3, 0.002] { _ = endpointer.feed(rms: rms) }
        #expect(endpointer.noise == 0.002)
        #expect(endpointer.feed(rms: 0.02).speech)
    }

    /// Loudness of real speech, frame by frame: the system's synthesiser saying "Open Safari and go
    /// to the news." and «Открой Сафари и зайди на новости.» into memory.
    static let spoken: [[Double]] = [
        [0.194, 0.213, 0.050, 0.169, 0.237, 0.077, 0.136, 0.107, 0.011, 0.207, 0.201, 0.203, 0.219, 0.208, 0.207, 0.154, 0.205, 0.131,
         0.060, 0.166, 0.162, 0.247, 0.228, 0.187, 0.144, 0.083, 0.013, 0.007],
        [0.135, 0.017, 0.004, 0.137, 0.215, 0.191, 0.035, 0.120, 0.082, 0.013, 0.172, 0.183, 0.209, 0.197, 0.118, 0.202, 0.161, 0.102,
         0.210, 0.202, 0.173, 0.201, 0.177, 0.158, 0.158, 0.099, 0.006, 0.017, 0.127, 0.069, 0.012],
    ]

    @Test(arguments: [1.0, 0.5, 0.3, 0.2, 0.1])
    func aVoiceThatWasThereFirstIsNotTakenForTheRoom(level: Double) {
        // Somebody begins at the click and the microphone opens a moment later, anywhere in the
        // sentence. A microphone is far quieter than the synthesiser: hence the levels.
        for sentence in Self.spoken {
            for cut in 0..<8 {
                let frames = sentence.dropFirst(cut).map { (ms: Endpointer.frameMs, rms: max(0.002, $0 * level)) }
                let result = run(frames + [(5000, 0.002)])
                #expect(result.spoke, "from frame \(cut) at \(level)")
                #expect((result.doneAt ?? .infinity) < Double(frames.count + 20) * Endpointer.frameMs)
            }
        }
    }

    @Test(arguments: [0.02, 0.05, 0.09, 0.12])
    func aFanIsTheRoomHoweverMuchItWavers(level: Double) {
        var endpointer = Endpointer()
        for index in 0..<94 { #expect(!endpointer.feed(rms: level * (0.85 + 0.1 * Double(index % 4))).speech) }
        #expect(endpointer.feed(rms: level * 5).speech)
    }

    @Test func whereItIsKnownToBeLoudAnyLevelIsTheRoom() {
        // After a minute of "speech" without a pause the room is measured again, and this time not taken for a voice.
        var endpointer = Endpointer(noise: .infinity)
        for _ in 0..<94 { #expect(!endpointer.feed(rms: 0.3).speech) }
        #expect(endpointer.noise == 0.3)
        var unknown = Endpointer()
        for _ in 0..<3 { _ = unknown.feed(rms: 0.3) }
        #expect(unknown.feed(rms: 0.3).speech)       // where nothing is known, that is somebody talking
    }

    @Test func onAnotherMicrophoneTheRoomIsMeasuredAgainAndTheWordsStillCount() {
        var endpointer = Endpointer(noise: 0.002)
        for _ in 0..<10 { _ = endpointer.feed(rms: 0.2) }
        endpointer.remeasure()
        #expect(endpointer.spoke)
        #expect(!endpointer.settled)
        var frames = 0
        while !endpointer.feed(rms: 0.03).done { frames += 1 }   // to the first one this was as loud as a voice
        #expect(frames == 18)                        // its room, and then a second of pause
    }

    @Test func aWordThatHasJustBegunIsNotCutOff() {
        // Six seconds without a word, and then one: it is heard out.
        let result = run([(5888, 0.002), (1000, 0.2), (5000, 0.002)])
        #expect(result.spoke)
        #expect(result.doneAt == 7936)               // a second after it
    }

    @Test func theRecognisersWordsAreTalkingWhereTheVoiceIsTooSoft() {
        var endpointer = Endpointer()
        for _ in 0..<30 { _ = endpointer.feed(rms: 0.011) }
        #expect(!endpointer.spoke)
        endpointer.heardWords()
        #expect(endpointer.spoke)
        #expect(!endpointer.loud)
        var frames = 0
        while !endpointer.feed(rms: 0.002).done { frames += 1 }
        #expect(frames == 31)                        // two seconds after the last of them
    }

    @Test func wordsReadLateDoNotHoldUpAVoiceTheLevelHears() {
        var endpointer = Endpointer(noise: 0.002)
        for _ in 0..<10 { _ = endpointer.feed(rms: 0.2) }
        for _ in 0..<10 { _ = endpointer.feed(rms: 0.002) }
        endpointer.heardWords()
        var frames = 0
        while !endpointer.feed(rms: 0.002).done { frames += 1 }
        #expect(frames == 5)                         // still one second after the voice
    }

    @Test func noiseThatStartsLaterCountsAsSpeechUntilTheCap() {
        // A known limit of the reference's detector, kept: the cap is what ends it.
        let result = run([(500, 0.002), (70_000, 0.2)])
        #expect(result.spoke)
        #expect(result.doneAt == 60_032)
    }

    @Test func theRoomIsTrackedOnlyWhileNobodyTalks() {
        var endpointer = Endpointer(noise: 0.01)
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
        _ = feed(&take, 23, rms: 0.03)               // a second and a half: until then it may have been a voice
        #expect(take.noise == nil)
        _ = feed(&take, 1, rms: 0.03, from: 23)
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

    @Test func whileTheRoomIsNotMeasuredEverythingIsKept() {
        // «Нет, стой.» from its first sound: only at the second word is it understood that somebody talks.
        let sentence = [0.061, 0.071, 0.057, 0.017, 0.002, 0.002, 0.002, 0.002, 0.003, 0.007, 0.003, 0.072, 0.065, 0.052, 0.026, 0.004]
        var take = Take<Int>(mode: .auto, feed: .fromSpeech)
        var transcribed: [Int] = []
        for (index, rms) in sentence.enumerated() {
            transcribed += take.feed(index, rms: rms).transcribe
            if index == 10 { #expect(transcribed.isEmpty) }
        }
        #expect(transcribed == Array(sentence.indices))   // the first is not lost

        // Once it is, half a second is enough.
        var silent = Take<Int>(mode: .auto, feed: .fromSpeech)
        _ = feed(&silent, 40, rms: 0.002)
        #expect(silent.feed(40, rms: 0.2).transcribe == Array(32...40))
    }

    @Test func silenceNeverEndsHandsFreeButAKnockDoes() {
        var take = Take<Int>(mode: .auto, feed: .fromSpeech)
        #expect(feed(&take, 5000, rms: 0.002).endedAt == nil)      // five minutes
        #expect(take.feed(5000, rms: 0.2).transcribe.count == 9)
        #expect(feed(&take, 200, rms: 0.002, from: 5001).endedAt == 5093)   // six seconds from the knock
        #expect(!take.spoke)
    }

    @Test func theEndOfASentenceForSomebodyElseIsLetGoBy() {
        var take = Take<Int>(mode: .auto, feed: .fromSpeech, endpointer: Endpointer(noise: 0.002), amid: true)
        #expect(feed(&take, 10, rms: 0.2).transcribed.isEmpty)
        #expect(feed(&take, 7, rms: 0.002, from: 10).transcribed.isEmpty)    // a gap between two words
        #expect(feed(&take, 10, rms: 0.2, from: 17).transcribed.isEmpty)
        #expect(feed(&take, 8, rms: 0.002, from: 27).transcribed.isEmpty)    // half a second: that sentence is over
        #expect(!take.spoke)
        #expect(feed(&take, 10, rms: 0.2, from: 35).transcribed == Array(35..<45))
        #expect(take.spoke)
        _ = feed(&take, 5, rms: 0.002, from: 45)
        #expect(take.whole)                          // the other sentence is no part of this one
    }

    @Test func whetherSomebodyIsInTheMiddleOfASentenceTakesHalfASecondToKnow() {
        var take = Take<Int>(mode: .auto, feed: .fromSpeech)
        #expect(take.talking == nil)
        _ = feed(&take, 9, rms: 0.002)
        #expect(take.talking == nil)                 // two hundred milliseconds of it said nothing at all
        _ = feed(&take, 2, rms: 0.002, from: 9)
        #expect(take.talking == false)
        _ = feed(&take, 500, rms: 0.002, from: 11)
        #expect(take.talking == false)               // and it stays so, however often its clock starts over
        _ = feed(&take, 2, rms: 0.2, from: 511)
        #expect(take.talking == true)
        _ = feed(&take, 7, rms: 0.002, from: 513)
        #expect(take.talking == true)                // the gap between two words
        _ = feed(&take, 1, rms: 0.002, from: 520)
        #expect(take.talking == false)

        // Until then it goes by what was known before it.
        var after = Take<Int>(mode: .auto, feed: .all, amid: true)
        _ = feed(&after, 7, rms: 0.002)
        #expect(after.talking == true)
        _ = feed(&after, 4, rms: 0.002, from: 7)
        #expect(after.talking == false)
    }

    @Test func aTakeIsWholeWhenNothingOfItWasCutOff() {
        func take(_ stretches: [(Int, Double)], amid: Bool? = nil) -> Take<Int> {
            var take = Take<Int>(mode: .auto, feed: .all, amid: amid), index = 0
            for (count, rms) in stretches {
                _ = feed(&take, count, rms: rms, from: index)
                index += count
            }
            return take
        }
        #expect(take([(8, 0.002), (10, 0.2), (3, 0.002)]).whole)
        #expect(!take([(8, 0.002), (10, 0.2)]).whole)                 // ended in the middle of a word
        #expect(!take([(3, 0.2), (12, 0.002), (10, 0.2), (3, 0.002)]).whole)   // somebody was talking as the microphone opened
        #expect(!take([(8, 0.002), (10, 0.2), (3, 0.002)], amid: true).whole)  // or, on an open one, right before it
        #expect(take([(4, 0.002), (10, 0.2), (3, 0.002)], amid: false).whole)
        #expect(!take([(8, 0.002), (3, 0.2), (3, 0.002)]).whole)      // hardly a sound
        var soft = take([(8, 0.002), (10, 0.011), (3, 0.002)])
        soft.heardWords()
        #expect(soft.spoke && !soft.whole)                            // read by the recogniser alone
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
