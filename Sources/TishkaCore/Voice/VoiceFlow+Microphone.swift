import Foundation

// The one microphone: who records on it, what a frame from it sets off, and the clock.
extension VoiceFlow {
    // MARK: - The microphone

    /// Who should be recording right now: dictation over a question over hands-free.
    private var wanted: Owner? {
        if dictating { return .dictation }
        if hold?.stage == .over { return nil }
        if asking { return .question }
        guard handsFree, !speaking else { return nil }
        if effects.confirmPending() { return .handsFree }   // a no counts at any time
        if let quietUntil, effects.now() < quietUntil { return nil }
        return awaitingReply && !effects.handsAtWork() ? nil : .handsFree
    }

    /// Make the microphone and the recording match the state. Called after every event.
    func reconcile() {
        quietUntil = quietUntil?.within(Self.afterSpeech, of: effects.now())   // the clock may have been set back
        let asked = effects.confirmPending()
        if asked, handsFree, speaking {   // his hands ask: he says no more, and listens
            effects.stopSpeaking()
            return speechEnded()
        }
        let wanted = self.wanted
        // A no counts at any time: while his hands ask, no end of a sentence is let go by.
        if let current = recording, current.owner != wanted || (asked && !current.take.transcribing) { drop(current) }
        // Through a hands-free session the microphone stays open, so no word falls into a gap
        // and the room is measured once.
        let needed = wanted != nil || handsFree
        if mic == .closed, needed {
            mic = .opening
            run { [self] in micOpened(await effects.openMic()) }
        } else if mic == .open, !needed {
            closed()
            effects.closeMic()
        }
        if mic == .open, recording == nil, let wanted {
            let endpointer = Endpointer(thresholds: thresholds, noise: roomNoise, quiet: asked ? .infinity : quiet)
            recording = Recording(owner: wanted, take: Take(mode: wanted == .dictation ? .held : .auto, feed: wanted == .handsFree && !asked ? .fromSpeech : .all,
                                                            endpointer: endpointer))
        }
        if asked { recording?.asked = true }
        if mic == .closed { quiet = .infinity }   // but not while it opens: a sentence cut in two by a change of device goes on
        // He reads from the first sentence of a reply to the last, gaps between them included.
        let reading = speaking || (spoken && voiced && replying)
        if reading != self.reading {
            self.reading = reading
            effects.setSpeaking(reading)
        }
        let escape = hold?.stage == .dictating || !untyped.isEmpty
        if escape != holdsEscape {
            holdsEscape = escape
            effects.holdEscape(escape)
        }
        let next = nextDeadline
        if next != scheduled {
            scheduled = next
            effects.schedule(next)
        }
    }

    private func micOpened(_ problem: VoiceProblem?) {
        guard mic == .opening else { return }
        let lost = lostEarly
        lostEarly = false
        if let problem {
            closed()
            return fail(problem)
        }
        mic = .open
        soundDue = effects.now().addingTimeInterval(Self.firstSound)
        if lost { return micLost() }
        reconcile()   // a stop that came while it was opening is honoured here: it closes again at once
    }

    /// The input device changed or went away; the shell has already closed the microphone.
    public func micLost() {
        lostEarly = mic == .opening
        guard mic == .open else { return }
        // A question or a dictation goes on with the next microphone: half of what was said is not
        // what was said. Hands-free waits for the end of the sentence and begins afresh.
        if let current = recording, current.owner == .handsFree { drop(current) }
        recording?.take.endpointer.remeasure()
        closed()
        let now = effects.now()
        // A headset arriving moves the sound more than once; three times in a moment is a device
        // that will not stay: stop trying.
        losses = losses.filter { now.timeIntervalSince($0) < 5 } + [now]
        if losses.count > 2 { return fail(.noMicrophone) }
        reconcile()
    }

    private func closed() {
        mic = .closed
        soundDue = nil
        roomNoise = nil   // another microphone hears the room at another level
    }

    /// The microphone cannot be had: say why, and let go of everything that wanted it.
    private func fail(_ problem: VoiceProblem) {
        Log.error("voice: no microphone (\(problem))")
        let announce = asking || handsFree || hold?.stage == .dictating
        if hold?.stage == .dictating {
            if let current = recording { dictationEnded(current) }   // what it heard so far is typed
            holdIsOver()
        } else if hold?.stage != .over {   // not a dictation yet (it may still be a tap): it is told once it is one
            hold?.problem = problem
            hold?.stage = .pressed
        }
        conversing = false
        endQuestion()
        setHandsFree(false)
        if announce { tell(problem) }
        reconcile()
    }

    /// One frame from the open microphone, with its loudness.
    public func frame(_ samples: [Float], rms: Double) {
        if soundDue != nil {   // it works
            soundDue = nil
            reconcile()
        }
        // Nobody listens, but somebody may be talking all the same (not he himself): the end of that sentence will not be for him either.
        let his = speaking || quietUntil.map { effects.now() < $0 } == true
        let loud = recording == nil && !his && rms > max(thresholds.minSpeech, (roomNoise ?? thresholds.unknownRoom) * thresholds.overNoise)
        quiet = loud ? 0 : quiet + Endpointer.frameMs
        guard var current = recording else { return }
        if effects.confirmPending() { current.asked = true }   // also while a question is recorded: nobody calls `refresh()` then
        let step = current.take.feed(samples, rms: rms)
        if !step.transcribe.isEmpty {
            if current.session == nil {
                let id = current.id, dictation = current.owner == .dictation
                current.session = effects.transcribe { [weak self] text in dictation ? self?.dictated(text, of: id) : self?.partial(text, of: id) }
            }
            for frame in step.transcribe { current.session?.feed(frame) }
        }
        // Nobody had anything to say to his hands: what is said from now on is for them only if they still ask.
        if current.asked, !current.take.spoke, current.take.endpointer.quiet >= Endpointer.silenceMs { current.asked = effects.confirmPending() }
        // A third of the pause that ends a question is over: likely enough it is the end. Hands-free hears the television as well.
        let pause = current.take.endpointer
        current.steady += Endpointer.frameMs
        if current.owner == .question, !current.asked, !step.ended, pause.loud, pause.quiet >= Self.earlyMs, current.steady >= Self.steadyMs, !current.text.isEmpty,
           current.pauses < Self.earlyTimes, !effects.chatBusy(), becoming == 0 {
            effects.early(current.text)
            (current.text, current.pauses) = ("", current.pauses + 1)
        }
        recording = current
        tell(level: step.level)
        let wordless = current.owner == .dictation && hold?.latched == true
            && effects.now().timeIntervalSince(hold?.wordsAt ?? effects.now()) >= Dictation.wordless
        guard step.ended || wordless else { return }
        switch current.owner {
        case .question: questionEnded(current, sendNow: false)
        case .handsFree: handsFreeEnded(current)
        case .dictation:   // as long as one can be, and the key is still down; or nobody talks any more
            dictationEnded(current)
            holdIsOver()
            reconcile()
        }
    }

    /// The recogniser has read this much of a dictation that is still going on. It is shown, and that is all: it is meant
    /// for the caret, so nothing in it is a command, or an answer to his hands.
    private func dictated(_ text: String, of id: UUID) {
        guard let current = recording, current.id == id, let hold else { return }
        let words = NoiseFilter.words(text)
        if words != current.words {
            recording?.words = words
            self.hold?.wordsAt = effects.now()
        }
        effects.dictated(text, hold.latched)
    }

    /// The recogniser has read this much of a recording that is still going on.
    private func partial(_ text: String, of id: UUID) {
        let words = NoiseFilter.words(text)
        guard let current = recording, current.id == id, words != current.words, !NoiseFilter.isNoise(text) else { return }
        recording?.words = words
        recording?.text = text
        recording?.steady = 0
        recording?.take.endpointer.whole = InstantCommand.isWhole(text)
        // "Open Notes and write …": they are there by the time the rest is said. Not before the sentence that came first, and not
        // for a voice so soft that nothing of it may be sent.
        let begun = InstantCommand.begun(text)
        if begun > current.begun, !current.asked, !effects.chatBusy(), becoming == 0, current.owner == .question || current.take.spoke {
            recording?.begun = begun
            effects.ahead(text)
        }
        // As soon as it is read: with a television on, or somebody who talks on, the end of the recording may be a minute away.
        if effects.confirmPending(), VoiceAnswer.isNo(text) {
            recording?.asked = true
            recording?.refused = true
            effects.cancelConfirm()
        }
        // They count as somebody talking, though too soft or too short to stand out from the room, where he
        // is known to be talked to: in a question, and while his hands ask, because a no may be like that.
        // Hands-free hears everything, and there they are as often a television's.
        if current.owner == .question || current.asked { recording?.take.endpointer.heardWords() }
        // A question shows while it is being asked, but not what goes nowhere: said over a reply, or while his hands ask.
        if current.owner == .question, !current.asked, !effects.chatBusy() || effects.handsAtWork() { effects.chatHeard(String(text.prefix(Self.chatLimit))) }
    }

    /// The recording is over; what it heard may still become text.
    func release(_ current: Recording) {
        recording = nil
        roomNoise = current.take.noise ?? roomNoise
        let heard = current.take.endpointer
        quiet = current.owner == .dictation && !heard.settled ? 0   // too short to know: somebody was talking
            : heard.whole ? .infinity : heard.quiet   // after a command the next one may follow at once
        tell(level: 0)
    }

    /// The dot swells by half a point for a tenth of the level. Less than that nobody sees, and a
    /// silent room would redraw it fifteen times a second for as long as hands-free is on.
    private func tell(level: Double) {
        guard level != self.level, level == 0 || abs(level - self.level) >= 0.1 else { return }
        self.level = level
        effects.setLevel(level)
    }

    /// The recording is not wanted any more: nothing of it goes anywhere, but a no to his hands counts.
    func drop(_ current: Recording) {
        release(current)
        guard current.asked, current.owner != .dictation, let session = current.session else {
            current.session?.cancel()
            return
        }
        run { [self] in onlyItsNo(await session.finish()) }
    }

    // MARK: - Time

    private var nextDeadline: Date? {
        var dates: [Date] = []
        if let hold {
            if hold.stage == .pressed, hold.problem == nil { dates.append(hold.since.addingTimeInterval(Dictation.micDelay)) }
            if hold.stage == .pressed || hold.stage == .armed { dates.append(hold.since.addingTimeInterval(Dictation.holdThreshold)) }
        }
        dates += [speechDue, soundDue].compactMap { $0 }
        if handsFree {
            let now = effects.now()
            dates += [replyDue, quietUntil].compactMap { $0 }.filter { $0 > now }
        }
        return dates.min()
    }

    /// Apply everything that depends on the clock. Safe to call at any time.
    public func tick() {
        let now = effects.now()
        if let hold {
            if now >= hold.since.addingTimeInterval(Dictation.micDelay) { arm() }
            if now >= hold.since.addingTimeInterval(Dictation.holdThreshold) { show() }
        }
        if let speechDue, now >= speechDue {   // the synthesiser never said it was done
            effects.stopSpeaking()
            speechEnded()
        }
        if let soundDue, now >= soundDue {   // it opened, and is deaf: nobody would ever be heard, and nobody told
            closed()
            effects.closeMic()
            fail(.noMicrophone)
        }
        scheduled = nil
        reconcile()
    }

    /// Something the flow reads through its effects has changed (a confirm appeared): look again.
    public func refresh() { reconcile() }
}
