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
        if awaitingReply, !effects.confirmPending() { return nil }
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
            let endpointer = Endpointer(thresholds: thresholds, noise: roomNoise)
            recording = Recording(owner: wanted, take: Take(mode: wanted == .dictation ? .held : .auto,
                                                           feed: wanted == .handsFree ? .fromSpeech : .all, endpointer: endpointer))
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
        roomNoise = nil
        if let current = recording { drop(current) }
        let now = effects.now()
        // Once is a pair of headphones; twice in a row is a device that will not stay: stop trying.
        if let lostAt, now.timeIntervalSince(lostAt) < 2 { return fail(.noMicrophone) }
        lostAt = now
        reconcile()
    }

    /// The microphone cannot be had: say why, and let go of everything that wanted it.
    private func fail(_ problem: VoiceProblem) {
        Log.error("voice: no microphone (\(problem))")
        var announce = asking || handsFree
        if hold?.shown == true {
            endHold()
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
        guard var current = recording else { return }
        let step = current.take.feed(samples, rms: rms)
        if !step.transcribe.isEmpty {
            if current.session == nil {
                var onPartial: (@MainActor @Sendable (String) -> Void)?
                if current.owner == .question { onPartial = { [weak self] text in self?.partial(text) } }
                current.session = effects.transcribe(onPartial)
            }
            for frame in step.transcribe { current.session?.feed(frame) }
        }
        recording = current
        effects.setLevel(step.level)
        guard step.ended else { return }
        switch current.owner {
        case .question: questionEnded(current, sendNow: false)
        case .handsFree: handsFreeEnded(current)
        case .dictation: dictationEnded(current)
        }
    }

    /// The question so far, shown while it is being asked.
    private func partial(_ text: String) {
        guard asking, !text.isEmpty else { return }
        effects.chatHeard(String(text.prefix(Self.chatLimit)))
    }

    /// The recording is over; what it heard may still become text.
    func release(_ current: Recording) {
        recording = nil
        // A minute of "speech" without a pause is a noise that began after the room was measured
        // (a fan, music): the room has changed, and the next take measures it again.
        roomNoise = current.take.full ? nil : current.take.noise ?? roomNoise
        effects.setLevel(0)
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
        scheduled = nil
        reconcile()
    }

    /// Something the flow reads through its effects has changed (a confirm appeared): look again.
    public func refresh() { reconcile() }
}
