import Foundation
import Testing
@testable import TishkaCore

/// Hands-free: listen, send, wait for the answer, listen again.
@MainActor @Suite struct HandsFreeFlowTests {
    @Test func itListensSendsWaitsForTheAnswerAndListensAgain() async {
        let rig = await VoiceRig.listening()
        #expect(rig.flow.handsFree)
        #expect(rig.handsFree == [true])
        #expect(rig.reveals == 1)
        #expect(rig.opens == 1)

        rig.transcripts = [.success("What time is it?"), .success("And tomorrow?")]
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
        #expect(rig.heard.isEmpty)      // the chat shows what it accepts by itself

        // While he is on it, nothing is recorded.
        rig.speech(1)
        #expect(rig.sessions.count == 1)

        rig.reply("It is noon.")
        #expect(rig.said.isEmpty)   // spoken replies are off
        rig.quiet(1)                // what was being said meanwhile was not for him, up to its pause
        await rig.utter()
        #expect(rig.sent == ["What time is it?", "And tomorrow?"])

        // One microphone, opened once, for the whole session.
        #expect(rig.opens == 1)
        #expect(rig.closes == 0)
        rig.flow.toggleHandsFree()
        #expect(rig.handsFree == [true, false])
        #expect(rig.closes == 1)
        #expect(rig.listening.isEmpty)   // the chat's own "Listening…" belongs to click-to-talk
        #expect(rig.notices.isEmpty)
    }

    /// Somebody who works by voice says one thing after the other, and each is done before the next is said.
    @Test func commandsFollowEachOtherWithoutAPause() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Open Notes."), .success("And press command N."), .success("What time is it?"), .success("what else")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?("Open")
        rig.partial?("Open Notes")
        rig.quiet(0.5)
        rig.speech(1)       // at once, while the first is still becoming text, and while it is being done
        await rig.settle()
        #expect(rig.sent == ["Open Notes."] && rig.sessions.count == 2 && rig.sessions[1].frames >= 15)
        rig.reply("Opened Notes.")
        rig.partial?("And press command N")
        rig.quiet(0.5)
        await rig.settle()
        #expect(rig.sent == ["Open Notes.", "And press command N."])
        rig.reply("Done.")
        // A question has a pause of its own, and then he thinks: what is said meanwhile is not for him.
        rig.speech(1)
        rig.partial?("What time is it")
        rig.quiet(0.9)
        await rig.settle()
        #expect(rig.sent.count == 2)
        rig.quiet(0.2)
        await rig.settle()
        #expect(rig.sent.count == 3)
        rig.speech(1)
        #expect(rig.sessions.count == 3)
    }

    /// Safari may take seconds to come up. What is said meanwhile is the next command.
    @Test(arguments: ["Safari on the left", "Open Safari and maximize it", "Open Notes and type hello"])
    func heListensOnWhateverTheCommandIs(first: String) async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success(first + "."), .success("Notes on the right.")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?(first)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == [first + "."])
        rig.speech(1)
        rig.reply("Done.")
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == [first + ".", "Notes on the right."])
    }

    /// Half a second is a breath as well: whoever has said "and" is not at the end.
    @Test func whoGoesOnIsHeardOut() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Open Notes and press command N.")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?("Open Notes")
        rig.quiet(0.4)
        rig.speech(0.3)
        rig.partial?("Open Notes and")
        rig.quiet(0.9)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        rig.speech(1)
        rig.partial?("Open Notes and press command N")
        rig.quiet(0.5)
        await rig.settle()
        #expect(rig.sent == ["Open Notes and press command N."] && rig.sessions.count == 1)
    }

    /// What a sentence begins with need not wait for its end.
    @Test func anAppIsOpenedWhileTheRestIsStillBeingSaid() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Open Notes and write a list."), .success("Open Mail and read it to me.")]
        rig.quiet(0.3)
        rig.speech(1)
        for words in ["Open Notes", "Open Notes and"] { rig.partial?(words) }
        #expect(rig.begun.isEmpty, "Notes may still be Notes Exporter")
        for words in ["Open Notes and write", "Open Notes and write a", "Open Notes and write a list"] { rig.partial?(words) }
        #expect(rig.begun == ["Open Notes and write"] && rig.sent.isEmpty)
        rig.quiet(1.2)
        await rig.settle()
        #expect(rig.sent == ["Open Notes and write a list."])
        rig.speech(1)
        rig.partial?("Open Mail and read it")
        #expect(rig.begun.count == 1, "he is busy with the first")
    }

    /// The model can be thinking already while he makes sure that a question is over.
    @Test func aPauseInAQuestionIsUsed() async {
        let rig = VoiceRig.raw()
        rig.transcripts = [.success("Tell me a story about cats and dogs.")]
        await rig.talk()
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?("tell me a story")
        rig.quiet(0.2)
        #expect(rig.early.isEmpty)
        rig.quiet(0.2)
        #expect(rig.early == ["tell me a story"] && rig.sent.isEmpty)
        rig.quiet(0.2)
        #expect(rig.early.count == 1, "nothing new was said")
        for more in ["about cats", "about cats and dogs", "about cats and dogs and mice"] {
            rig.speech(1)
            rig.partial?("tell me a story " + more)
            rig.quiet(0.4)
        }
        #expect(rig.early == ["tell me a story", "tell me a story about cats", "tell me a story about cats and dogs"], "each may cost a request")
        rig.quiet(1)
        await rig.settle()
        #expect(rig.sent.count == 1)
    }

    /// The recogniser is behind the voice, and its last words come one by one into the silence.
    @Test func wordsThatStillComeAreWaitedFor() async {
        let rig = VoiceRig.raw()
        await rig.talk()
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?("find a video about")
        rig.quiet(0.2)
        rig.partial?("find a video about ca")
        rig.quiet(0.15)
        rig.partial?("find a video about cats")
        rig.quiet(0.15)
        #expect(rig.early.isEmpty)
        rig.quiet(0.15)
        #expect(rig.early == ["find a video about cats"])
    }

    /// Hands-free hears the television as well, and what is said over his work is for the task he is at.
    @Test func aPauseIsLeftAloneWhereItIsNoQuestionToHim() async {
        let free = await VoiceRig.listening()
        free.quiet(0.3)
        free.speech(1)
        free.partial?("press the blue button")
        free.quiet(0.5)
        #expect(free.early.isEmpty)
        let busy = VoiceRig.raw()
        await busy.talk()
        busy.chatBusy = true
        busy.quiet(0.3)
        busy.speech(1)
        busy.partial?("press the blue button")
        busy.quiet(0.5)
        #expect(busy.early.isEmpty)
    }

    /// Where no model has hands it may be opened only once all of it are commands, and the hands are asked again then.
    @Test func theHandsAreAskedAgainOnceItIsAWholeCommand() async {
        let rig = await VoiceRig.listening()
        rig.quiet(0.3)
        rig.speech(1)
        for words in ["Open Notes and", "Open Notes and type", "Open Notes and type hello", "Open Notes and type hello there"] { rig.partial?(words) }
        #expect(rig.begun == ["Open Notes and type", "Open Notes and type hello"])
    }

    /// Nothing of a voice that is too soft or too short is sent. So nothing is opened for it either.
    @Test func whatIsNotHeardOpensNothing() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Open Notes and write a list.")]
        rig.quiet(2)
        rig.frames(3, rms: 0.05)   // 0.2 s of it stand out from the room
        rig.partial?("Open Notes and write a list")
        rig.quiet(7)
        await rig.settle()
        #expect(rig.sent.isEmpty && rig.begun.isEmpty)
    }

    /// The first sentence is still becoming text, and it is meant for the app that is in front.
    @Test func oneSentenceComesAfterTheOther() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Press Save."), .success("Open Mail and write to Ana.")]
        rig.slowTranscripts = true
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?("Press Save")
        rig.quiet(0.6)
        rig.speech(1)
        rig.partial?("Open Mail and write")
        #expect(rig.sent.isEmpty && rig.begun.isEmpty, "Mail would come forward, and Save be pressed there")
        rig.sessions.forEach { $0.deliver() }
        await rig.settle()
    }

    /// A dictation is typed only into the app it was meant for. It is still being tidied, and Mail would come in between.
    @Test func aDictationIsTypedBeforeAnotherAppComesForward() async {
        let (tidied, goOn) = AsyncStream<Void>.makeStream()
        let rig = VoiceRig(llm: VoiceTestLLM { _ in
            for await _ in tidied { break }
            return LLMReply(turn: LLMAssistantTurn(text: "I'll be ten minutes late."), stop: .end)
        })
        rig.flow.toggleHandsFree()
        await rig.settle()
        rig.transcripts = [.success("I'll be ten minutes late"), .success("Open Mail and write to Ana.")]
        await rig.hold()
        for _ in 0..<5000 where rig.llm.requests.isEmpty { try? await Task.sleep(nanoseconds: 1_000_000) }
        rig.quiet(2)
        rig.speech(1)
        rig.partial?("Open Mail and write")
        #expect(rig.partial != nil && rig.pasted.isEmpty && rig.begun.isEmpty)
        goOn.yield()
        await rig.settle()
        #expect(rig.pasted.count == 1)
    }

    /// "My back hurts on the right" is made like "Safari on the right", and half a second is a breath.
    @Test(arguments: ["My back hurts on the right", "I live next to the station", "У меня болит спина справа", "Мама и папа рядом"])
    func whoOnlyTalksIsHeardOut(said: String) async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success(said)]
        rig.quiet(0.3)
        rig.speech(1)
        rig.partial?(said)
        rig.quiet(0.6)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        rig.quiet(0.6)
        await rig.settle()
        #expect(rig.sent == [said])
    }

    @Test(arguments: [8, 92, 93, 94, 95, 187, 1000])
    func nothingIsTranscribedUntilSomebodyTalks(silentFrames: Int) async {
        // Listening once began afresh every six seconds, and lost what was being said just then.
        let rig = await VoiceRig.listening()
        rig.frames(silentFrames, rms: 0.002)
        #expect(rig.sessions.isEmpty)
        rig.transcripts = [.success("Hello there"), .success("there")]
        rig.frames(15, rms: 0.2)
        rig.frames(18, rms: 0.002)
        await rig.settle()
        #expect(rig.sent == ["Hello there"])
        #expect(rig.sessions.count == 1)
        #expect(rig.sessions.first?.frames == 8 + 15 + 16)   // the half second before the first sound, the words, the pause
    }

    @Test func theFirstSentenceAfterSwitchingItOnIsHeard() async {
        let rig = await VoiceRig.listening()
        rig.speech(0.5)
        rig.flow.toggleHandsFree()              // off in the middle of a sentence, and that is long ago now
        rig.transcripts = [.success("What time is it?")]
        rig.flow.toggleHandsFree()
        await rig.settle()
        for rms in EndpointerTests.spoken[0] { rig.frames(1, rms: rms) }   // he is being talked to before the first frame arrives
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
        #expect((rig.sessions.last?.frames ?? 0) >= EndpointerTests.spoken[0].count)   // from its first sound, not from where the room was understood
    }

    /// For a moment after he has spoken he hears nothing. With the clock set back that moment would last until its hour comes again.
    @Test func aClockSetBackDoesNotLeaveHimDeaf() async {
        let rig = await VoiceRig.listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story"), .success("And another one")]
        await rig.utter()
        rig.reply("Once upon a time.")
        rig.flow.speechEnded()
        rig.quiet(60)
        rig.now -= 3600
        for _ in 1...2 { rig.flow.toggleHandsFree() }   // off and on again
        await rig.settle()
        rig.quiet(1)
        await rig.utter()
        #expect(rig.sent == ["Tell me a story", "And another one"])
    }

    @Test func oneBangDoesNotLetSoftTalkIntoTheChat() async {
        // A television next door: the recogniser reads it, though nothing of it stands out from the room.
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("and now the weather for tomorrow")]
        rig.quiet(0.5)
        rig.frames(1, rms: 0.3)
        for count in 1...40 {
            rig.frames(15, rms: 0.009)
            rig.partial?(String(repeating: "word ", count: count))
        }
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.first?.cancelled == true)
        #expect((rig.sessions.first?.frames ?? .max) < 110)     // six seconds after the bang it is over
        #expect(rig.sessions.count == 1)
        #expect(rig.heard.isEmpty)
    }

    @Test func aSilentRoomDoesNotKeepTellingTheIslandTheSameLevel() async {
        let rig = await VoiceRig.listening()
        rig.quiet(1)
        let before = rig.levels.count
        for index in 0..<160 { rig.frames(1, rms: 0.002 + 0.003 * Double(index % 3)) }   // ten seconds, never quite the same
        #expect(rig.levels.count == before)
        rig.speech(0.5)
        rig.quiet(1.1)
        #expect(rig.levels.dropFirst(before) == [1, 0.02, 0])
    }

    @Test func whatIsSaidWhileNoiseBecomesTextIsNotLost() async {
        let rig = await VoiceRig.listening()
        rig.slowTranscripts = true
        rig.transcripts = [.success("[BLANK_AUDIO]"), .success("What time is it?")]
        rig.quiet(0.3)
        rig.speech(1)       // a door, say
        rig.quiet(1.1)
        rig.speech(1)       // the user, while the recogniser is still on the door
        #expect(rig.sessions.count == 2)
        rig.sessions.first?.deliver()
        for _ in 0..<100 { await Task.yield() }
        #expect(rig.sessions.last?.cancelled == false)
        rig.quiet(1.1)
        rig.sessions.last?.deliver()
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func whatWasSaidFirstIsTakenFirstHoweverLongItTakesToRead() async {
        let rig = await VoiceRig.listening()
        rig.slowTranscripts = true
        rig.transcripts = [.success("What time is it?"), .success("I mean in Tokyo.")]
        for _ in 0..<2 {
            rig.speech(1)
            rig.quiet(1.1)
        }
        rig.sessions.last?.deliver()
        for _ in 0..<100 { await Task.yield() }
        #expect(rig.sent.isEmpty)
        rig.sessions.first?.deliver()
        await rig.settle()
        #expect(rig.sent == ["What time is it?"])   // and the second was said while he is on it
    }

    /// "Find me the mail." He is at it. "No, the calendar." That is what being talked to while he works is for.
    @Test func whileHisHandsAreAtWorkWhatIsSaidIsForThem() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = ["Find me the mail", "no, the calendar", "Thank you.", "and find Monday"].map { .success($0) }
        await rig.utter()
        rig.speech(1)
        #expect(rig.sessions.count == 1, "he is still thinking about what to do: nobody listens yet")
        rig.quiet(1.1)
        rig.working = true
        rig.flow.refresh()
        for _ in 0..<3 { await rig.utter() }
        #expect(rig.interjected == ["no, the calendar", "and find Monday"], "and not what is said in passing")
        #expect(rig.sent == ["Find me the mail"] && rig.notices.isEmpty)

        rig.working = false
        rig.flow.refresh()
        rig.speech(1)
        #expect(rig.sessions.count == 4, "his hands are done, and he is at his answer")
        rig.reply("Done.")
        rig.transcripts = [.success("thanks, what is next?")]
        rig.quiet(1)
        await rig.utter()
        #expect(rig.sent == ["Find me the mail", "thanks, what is next?"])
    }

    /// He is thinking, and the user talks to somebody else, or on after a dictation. His answer comes in the middle of that
    /// sentence, or his hands begin: up to its pause none of it is for him.
    @Test(arguments: [false, true], [false, true])
    func theRestOfASentenceThatWasNotForHimIsNotForHimEither(dictated: Bool, handsBegin: Bool) async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("What time is it?")] + (dictated ? [.success("My PIN is")] : [])
            + [.success("four four one two"), .success("And tomorrow?")]
        rig.quiet(2)
        await rig.utter()
        if dictated {
            await rig.press()
            rig.speech(1)
            rig.flow.keyUp(at: 101.3)
        }
        rig.speech(2)
        if handsBegin {
            rig.working = true
            rig.flow.refresh()
        } else {
            rig.reply("It is noon.")
        }
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["What time is it?"] && rig.interjected.isEmpty)
        // What is said after the pause is.
        rig.transcripts = [.success("And tomorrow?")]
        await rig.utter()
        #expect(rig.sent.dropFirst() + rig.interjected == ["And tomorrow?"])
    }

    @Test func aRecogniserThatReadsNothingIsMentionedOnce() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.failure(.failed), .success("Hello?"), .failure(.failed), .failure(.failed), .failure(.failed)]
        await rig.utter()
        await rig.utter()
        rig.reply("Yes?")
        await rig.utter()
        #expect(rig.sent == ["Hello?"] && rig.notices.isEmpty, "now and then one cannot be read")
        for _ in 0..<2 { await rig.utter() }
        #expect(rig.notices == [VoiceProblem.failed.notice] && rig.flow.handsFree)
    }

    /// One click or one switch, and then a television that talks as loudly as a person, with nobody at the Mac.
    @Test(arguments: [false, true], [false, true])
    func aTelevisionIsNotAnsweredForEver(byClick: Bool, somebodyIsThere: Bool) async {
        let rig = byClick ? VoiceRig.raw() : await VoiceRig.listening()
        let began = rig.now
        rig.flow.effects.untouched = { somebodyIsThere ? 1 : rig.now.timeIntervalSince(began) }
        rig.store.update { $0.speak = true }
        rig.transcripts = (0..<40).map { .success("and now the news, part \($0)") }
        if byClick { await rig.talk() }
        for _ in 0..<30 {
            let sent = rig.sent.count
            await rig.utter()
            guard rig.sent.count > sent else { break }
            rig.reply("How interesting.")
            rig.flow.speechEnded()
            rig.quiet(1)
            await rig.settle()
        }
        #expect(rig.sent.count == (somebodyIsThere ? 30 : 20))
        #expect(rig.notices.count == (somebodyIsThere ? 0 : 1))
        #expect((rig.flow.handsFree || rig.flow.asking) == somebodyIsThere)
    }

    @Test func whatIsDroppedHoldsNobodyUp() async {
        let rig = await VoiceRig.listening()
        rig.slowTranscripts = true
        rig.transcripts = [.success("never read to the end"), .success("What time is it?")]
        rig.speech(1)
        rig.quiet(1.1)
        rig.flow.toggleHandsFree()
        rig.slowTranscripts = false
        rig.flow.talk()
        await rig.untilMicOpens()
        rig.speech(1)
        rig.quiet(1.1)
        for _ in 0..<100 { await Task.yield() }
        #expect(rig.sent == ["What time is it?"])
        rig.sessions.first?.deliver()
        await rig.settle()
        #expect(rig.sent.count == 1)
    }

    @Test func aBusyChatDropsTheUtteranceWithoutAWord() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("First"), .success("Second")]
        rig.chatBusy = true
        await rig.utter()
        #expect(rig.sent.isEmpty)
        #expect(rig.notices.isEmpty)
        // And goes on listening.
        rig.chatBusy = false
        await rig.utter()
        #expect(rig.sent == ["Second"])
    }

    @Test func noAnswerForAMinuteAndHeListensAgain() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Anyone there?"), .success("Hello?")]
        await rig.utter()
        #expect(rig.sent == ["Anyone there?"])
        #expect(rig.scheduled == rig.now.addingTimeInterval(60))

        rig.advance(59)
        rig.speech(1)
        #expect(rig.sessions.count == 1)   // still waiting

        rig.advance(1)
        rig.chatBusy = false   // it is free again, and nobody said so
        rig.quiet(1)
        await rig.utter()
        #expect(rig.sent == ["Anyone there?", "Hello?"])
    }

    @Test func nothingListensWhileHeTalksNorRightAfter() async {
        let rig = await VoiceRig.listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("What time is it?"), .success("And in Tokyo?")]
        await rig.utter()

        rig.reply("It is noon. Time for", end: false)
        #expect(rig.said == ["It is noon."])
        rig.flow.speechEnded()          // a gap between two sentences of one reply
        rig.advance(1)
        rig.speech(1)
        #expect(rig.sessions.count == 1)

        rig.reply(" lunch.")
        #expect(rig.said == ["It is noon.", "Time for lunch."])
        rig.speech(1)                   // his own voice in the microphone
        #expect(rig.sessions.count == 1)

        rig.flow.speechEnded()
        rig.speech(0.2)                 // the room still rings
        #expect(rig.sessions.count == 1)
        rig.advance(0.3)
        await rig.utter()
        #expect(rig.sent == ["What time is it?", "And in Tokyo?"])
        #expect(rig.listening.isEmpty)  // hands-free never opens the chat's own listening row
    }

    @Test func switchingItOffAlsoStopsHimTalking() async {
        let rig = await VoiceRig.listening()
        rig.store.update { $0.speak = true }
        rig.transcripts = [.success("Tell me a story")]
        await rig.utter()
        rig.reply("Once upon a time. There was", end: false)
        #expect(rig.said == ["Once upon a time."])
        let stops = rig.stops
        rig.flow.toggleHandsFree()
        #expect(rig.stops == stops + 1)
        rig.reply(" a house spirit. The end.")   // the rest of the reply stays unspoken
        #expect(rig.said == ["Once upon a time."])
        #expect(!rig.micIsOpen)
    }

    @Test func noiseFillersAndPassingRemarksAreNotQuestions() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success(" you"), .success("[BLANK_AUDIO]"), .success("Thank you."), .success("Хм…"), .success("Привет, Тишка")]
        for _ in 0..<5 { await rig.utter() }
        #expect(rig.sent == ["Привет, Тишка"])
        #expect(rig.notices.isEmpty)
    }

    @Test func aClickToTalkOnTopTakesTheMicrophoneAndGivesItBack() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("dropped"), .success("What is on port 3000?"), .success("And 8080?")]
        rig.quiet(0.3)
        rig.speech(0.5)                 // hands-free is in the middle of an utterance
        #expect(rig.sessions.count == 1)

        rig.flow.talk()
        #expect(rig.sessions.first?.cancelled == true)
        #expect(rig.listening == [true])
        rig.quiet(0.2)                  // a question is transcribed from its first frame
        #expect(rig.sessions.count == 2)
        rig.speech(1)
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.listening == [true, false])
        #expect(rig.sent == ["What is on port 3000?"])

        rig.reply("Nothing.")
        await rig.utter()               // hands-free again, on the same open microphone
        #expect(rig.sent == ["What is on port 3000?", "And 8080?"])
        #expect(rig.opens == 1)
        #expect(rig.closes == 0)
        #expect(rig.flow.handsFree)
    }

    @Test func aRecordingCutShortBeforeItMeasuredTheRoomHandsOnNoLevel() async {
        let rig = await VoiceRig.listening()             // the microphone is open and not one frame has come
        rig.flow.talk()                         // a question on top, at once
        rig.frames(110, rms: 0.05)              // seven seconds of a loud fan and nobody talking
        await rig.settle()
        #expect(rig.listening == [true, false]) // the fan was measured as the room, not taken for a voice
        #expect(rig.sent.isEmpty)
    }

    @Test func switchingItOnEndsAQuestionBeingRecorded() async {
        let rig = VoiceRig()
        await rig.talk()
        rig.quiet(0.3)
        rig.speech(0.5)
        rig.flow.toggleHandsFree()
        #expect(rig.listening == [true, false])
        #expect(rig.sessions.first?.cancelled == true)
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.opens == 1)         // the microphone it already had
        #expect(rig.flow.handsFree)
    }

    @Test func switchingItOffDropsWhatWasBeingTranscribed() async {
        let rig = await VoiceRig.listening()
        rig.slowTranscripts = true
        rig.transcripts = [.success("Too late")]
        rig.quiet(0.3)
        rig.speech(1)
        rig.quiet(1.1)
        rig.flow.toggleHandsFree()
        #expect(!rig.micIsOpen)
        rig.sessions.first?.deliver()
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(!rig.flow.handsFree)
    }

    @Test func withoutPermissionItStaysOffAndSaysWhatToAllow() async {
        let rig = VoiceRig()
        rig.problems = [.speechRecognition]
        rig.flow.toggleHandsFree()
        await rig.settle()
        #expect(!rig.flow.handsFree)
        #expect(rig.handsFree.isEmpty)
        #expect(rig.opens == 0)
        #expect(rig.notices == [VoiceProblem.speechRecognition.notice])
    }

    @Test func oneUnreadableUtteranceIsLetGoButAMissingLanguageSwitchesItOff() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.failure(.failed), .failure(.languageUnavailable("ru-RU"))]
        await rig.utter()
        #expect(rig.flow.handsFree)
        #expect(rig.notices.isEmpty)
        await rig.utter()
        #expect(!rig.flow.handsFree)
        #expect(rig.handsFree == [true, false])
        #expect(rig.notices == [VoiceProblem.languageUnavailable("ru-RU").notice])
        #expect(!rig.micIsOpen)
    }

    @Test func aMicrophoneThatWillNotOpenSwitchesItOff() async {
        let rig = VoiceRig()
        rig.micProblem = .noMicrophone
        rig.flow.toggleHandsFree()
        await rig.settle()
        #expect(rig.handsFree == [true, false])
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
        #expect(rig.opens == 1)         // and it does not keep trying
    }

    @Test func anotherMicrophoneHearsTheRoomAtItsOwnLevel() async {
        let rig = await VoiceRig.listening()
        rig.transcripts = [.success("Can you hear me now?")]
        rig.frames(30, rms: 0.05)       // the first one is near the fan
        await rig.loseMic()
        // The next one is not, and is spoken into at once: that is a voice, and not half as loud as the fan would need.
        for rms in EndpointerTests.spoken[0] { rig.frames(1, rms: max(0.002, rms * 0.5)) }
        rig.quiet(1.1)
        await rig.settle()
        #expect(rig.sent == ["Can you hear me now?"])
        #expect((rig.sessions.first?.frames ?? 0) >= EndpointerTests.spoken[0].count)
    }

    /// Switched on while a question is being recorded, or the microphone changes. Where it was closed until then nobody
    /// can know: a voice that is there from the first frame is somebody who began at once (`theFirstSentenceAfter…`).
    @Test(arguments: [false, true])
    func theRestOfASentenceBegunBeforeHeListenedIsLetGoBy(anotherMicrophone: Bool) async {
        let rig = VoiceRig.raw()
        if anotherMicrophone { rig.flow.toggleHandsFree() } else { rig.flow.talk() }
        await rig.settle()
        rig.transcripts = [.success("Move everything to the trash"), .success("except the photos")]
        rig.quiet(0.3)
        rig.speech(1)
        if anotherMicrophone { await rig.loseMic() } else { rig.flow.toggleHandsFree() }
        for pause in [0.3, 0.9, 1.1] {
            rig.speech(1)
            rig.quiet(pause)
        }
        await rig.settle()
        #expect(rig.sent.isEmpty)
        #expect(rig.sessions.count == 1)
        rig.transcripts = [.success("What time is it?")]
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
    }

    @Test func aHeadsetArrivingIsSurvivedButNotADeviceThatWillNotStay() async {
        let rig = await VoiceRig.listening()
        await rig.loseMic()             // headphones appear
        rig.advance(1.2)
        await rig.loseMic()             // and switch to call mode
        #expect(rig.opens == 3)
        #expect(rig.flow.handsFree)
        rig.transcripts = [.success("Still here?")]
        await rig.utter()
        #expect(rig.sent == ["Still here?"])

        rig.advance(600)                // much later, another device: the same again
        await rig.loseMic()
        rig.advance(2)
        await rig.loseMic()
        #expect(rig.opens == 5)
        #expect(rig.flow.handsFree)
        rig.advance(2)
        await rig.loseMic()             // the third time in five seconds: it will not stay
        #expect(rig.opens == 5)
        #expect(!rig.flow.handsFree)
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])
    }

    @Test func aMicrophoneWithoutASoundIsGivenUp() async {
        let rig = await VoiceRig.listening()
        rig.advance(4)                          // a headset takes a second or two
        #expect(rig.flow.handsFree)
        rig.advance(2)
        await rig.settle()
        #expect(!rig.flow.handsFree)
        #expect(!rig.micIsOpen)
        #expect(rig.closes == 1)
        #expect(rig.opens == 1)
        #expect(rig.notices == [VoiceProblem.noMicrophone.notice])

        rig.flow.toggleHandsFree()              // one that works is not asked for more than its first sound
        await rig.settle()
        rig.quiet(0.1)
        #expect(rig.scheduled == nil)
    }

    @Test func aMicrophoneLostWhileItOpensIsOpenedAgain() async {
        let rig = VoiceRig()
        rig.slowMic = true
        rig.flow.toggleHandsFree()
        await Task.yield()
        rig.flow.micLost()                      // a headset switches to call mode as its microphone opens
        await rig.finishOpening()
        #expect(rig.opens == 2)
        rig.transcripts = [.success("What time is it?")]
        await rig.utter()
        #expect(rig.sent == ["What time is it?"])
    }
}
