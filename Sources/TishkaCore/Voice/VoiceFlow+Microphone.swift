import Foundation

// The one microphone: who records on it, what a frame from it sets off, and the clock.
extension VoiceFlow {
    // MARK: - The microphone

    /// Who should be recording right now: dictation over a question over hands-free.
    private var wanted: Owner? {
        if hold?.armed == true { return .dictation }
        if asking { return .question }
        guard handsFree, !speaking else { return nil }
        if let quietUntil, effects.now() < quietUntil { return nil }
        if awaitingReply, effects.confirmAsked() == nil { return nil }
        return .handsFree
    }

    /// Make the microphone and the recording match the state. Called after every event.
    func reconcile() {
        let wanted = self.wanted
        if let current = recording, current.owner != wanted { drop(current) }
        // Through a hands-free session the microphone stays open, so no word falls into a gap
        // and the room is measured once.
        let needed = wanted != nil || handsFree
        if mic == .closed, needed {
            mic = .opening
            run { [self] in micOpened(await effects.openMic()) }
        } else if mic == .open, !needed {
            mic = .closed
            roomNoise = nil
            effects.closeMic()
        }
        if mic == .open, recording == nil, let wanted {
            recordings += 1
            recording = Recording(id: recordings, owner: wanted, since: hearsFrom,
                                  take: Take(mode: wanted == .dictation ? .held : .auto, feed: wanted == .handsFree ? .fromSpeech : .all,
                                             endpointer: Endpointer(thresholds: thresholds, noise: roomNoise), amid: amid))
        }
        if mic != .opening { amid = nil }   // a sentence cut in two by a change of device is still going on when the next one opens
        // He reads from the first sentence of a reply to the last, gaps between them included.
        let reading = speaking || (spoken && voiced && replying)
        if reading != self.reading {
            self.reading = reading
            effects.setSpeaking(reading)
        }
        let next = nextDeadline
        if next != scheduled {
            scheduled = next
            effects.schedule(next)
        }
    }

    private func micOpened(_ problem: VoiceProblem?) {
        guard mic == .opening else { return }
        if let problem {
            mic = .closed
            return fail(problem)
        }
        mic = .open
        reconcile()   // a stop that came while it was opening is honoured here: it closes again at once
    }

    /// The input device changed or went away; the shell has already closed the microphone.
    public func micLost() {
        guard mic == .open else { return }
        mic = .closed
        // A question or a dictation goes on with the next microphone: half of what was said is not
        // what was said. But there is a hole in it now, so it approves nothing.
        if let current = recording, current.owner == .handsFree { drop(current) }
        recording?.since = .distantPast
        recording?.take.remeasure()
        roomNoise = nil   // another microphone hears the room at another level
        let now = effects.now()
        // A headset arriving moves the sound more than once; three times in a moment is a device
        // that will not stay: stop trying.
        losses = losses.filter { now.timeIntervalSince($0) < 5 } + [now]
        if losses.count > 2 { return fail(.noMicrophone) }
        reconcile()
    }

    /// The microphone cannot be had: say why, and let go of everything that wanted it.
    private func fail(_ problem: VoiceProblem) {
        Log.error("voice: no microphone (\(problem))")
        var announce = asking || handsFree
        if hold?.shown == true {
            if let current = recording { dictationEnded(current) } else { endHold() }   // what it heard so far is typed
            announce = true
        } else if hold != nil {   // not a dictation yet (it may still be a tap): it is told once it is one
            hold?.problem = problem
            hold?.armed = false
        }
        conversing = false
        endQuestion()
        if handsFree { setHandsFree(false) }
        if announce { tell(problem) }
        reconcile()
    }

    /// One frame from the open microphone, with its loudness.
    public func frame(_ samples: [Float], rms: Double) {
        makeWayForAnswer()
        guard var current = recording else { return }
        let step = current.take.feed(samples, rms: rms)
        if !step.transcribe.isEmpty {
            if current.session == nil {
                var onPartial: (@MainActor @Sendable (String) -> Void)?
                if current.owner != .dictation { onPartial = { [weak self, id = current.id] text in self?.partial(text, of: id) } }
                current.session = effects.transcribe(onPartial)
            }
            for frame in step.transcribe { current.session?.feed(frame) }
        }
        recording = current
        tell(level: step.level)
        guard step.ended else { return }
        switch current.owner {
        case .question: questionEnded(current, sendNow: false)
        case .handsFree: handsFreeEnded(current)
        case .dictation: dictationEnded(current)
        }
    }

    /// What arrives from now on was said after this moment.
    private var hearsFrom: Date { effects.now().addingTimeInterval(-Self.frameAge) }

    /// A yes counts only in a recording begun once the question had been up for a moment
    /// (`answered`). One that is open since before makes way for a new one as soon as nobody is
    /// talking, so that nothing said earlier, not even the half second kept from before the first
    /// sound, can be part of the answer.
    private func makeWayForAnswer() {
        guard let current = recording, current.owner != .dictation, !current.take.spoke, current.take.talking != true,
              let from = yesCountsFrom, current.since < from, hearsFrom >= from else { return }
        drop(current)
        reconcile()
    }

    /// The recogniser has read this much of a recording that is still going on.
    private func partial(_ text: String, of id: Int) {
        let words = NoiseFilter.words(text)
        guard let current = recording, current.id == id, words != current.words, !NoiseFilter.isNoise(text) else { return }
        recording?.words = words
        recording?.take.heardWords()
        // A question shows while it is being asked, unless a reply is arriving: showing it would wipe that off the screen.
        if current.owner == .question, !effects.chatBusy() { effects.chatHeard(String(text.prefix(Self.chatLimit))) }
    }

    /// The recording is over; what it heard may still become text.
    func release(_ current: Recording) {
        recording = nil
        // A minute of "speech" without a pause is a noise that began after the room was measured
        // (a fan, music): the room has changed, and the next take measures it again.
        roomNoise = current.take.full ? .infinity : current.take.noise ?? roomNoise
        amid = current.take.talking
        tell(level: 0)
    }

    /// The dot swells by half a point for a tenth of the level. Less than that nobody sees, and a
    /// silent room would redraw it fifteen times a second for as long as hands-free is on.
    private func tell(level: Double) {
        guard level != self.level, level == 0 || abs(level - self.level) >= 0.1 else { return }
        self.level = level
        effects.setLevel(level)
    }

    /// The recording is not wanted any more: nothing of it goes anywhere.
    private func drop(_ current: Recording) {
        release(current)
        current.session?.cancel()
    }

    // MARK: - Time

    private var nextDeadline: Date? {
        var dates: [Date] = []
        if let hold {
            if !hold.armed, hold.problem == nil { dates.append(hold.since.addingTimeInterval(Dictation.micDelay)) }
            if !hold.shown { dates.append(hold.since.addingTimeInterval(Dictation.holdThreshold)) }
        }
        if let speechDue { dates.append(speechDue) }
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
        scheduled = nil
        reconcile()
    }

    /// Something the flow reads through its effects has changed (a confirm appeared): look again.
    public func refresh() { reconcile() }
}
