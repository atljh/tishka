import Foundation

/// Everything voice decides: who has the microphone, when a question is sent, when hands-free
/// listens again, what is read out loud. It touches no system API; the shell feeds it events
/// (a click, a key, a frame of audio, "the microphone is open") and carries out `effects`.
///
/// There is one microphone and one rule for it: dictation over a question over hands-free. What
/// should be recording right now is worked out from the state after every event (`reconcile`),
/// never remembered as a step in a sequence, so no order of clicks and keys can leave a second
/// recorder running or a stopped one alive.
///
/// Time: like the island, it starts no timers. It hands the next moment it needs `tick()` to
/// `effects.schedule`.
@MainActor public final class VoiceFlow {
    /// Hands-free waits this long for his answer before it listens again regardless.
    static let replyWait: TimeInterval = 60
    /// So long a pause may be the end of a question to him; and how many of them count in one.
    static let earlyMs = 300.0, steadyMs = 200.0, earlyTimes = 3
    /// The room still rings for a moment after he stops talking: hands-free starts listening
    /// only then, so he never takes his own last word for an answer.
    static let afterSpeech: TimeInterval = 0.3
    /// A microphone that has opened gives its first sound within this long; a Bluetooth one takes a second or two.
    static let firstSound: TimeInterval = 5
    /// A television talks as loudly as a person does. After this many questions with no hand at the mouse or the
    /// keyboard between them nobody is there to hear the answers, and he stops listening.
    static let questionsAlone = 20
    /// The chat takes this many characters; a longer transcript is cut.
    static let chatLimit = 4000

    /// Set once, by whoever makes the flow, before the first event.
    public var effects = VoiceEffects()
    /// Hands-free listening is on.
    public private(set) var handsFree = false

    let settings: @MainActor () -> Settings
    let llm: any LLMClient
    let thresholds: Endpointer.Thresholds

    /// - Parameters:
    ///   - settings: the settings as they are now; read at every decision, never kept.
    ///   - llm: tidies dictations (the fast tier).
    public init(settings: @escaping @MainActor () -> Settings, llm: any LLMClient,
                thresholds: Endpointer.Thresholds = Endpointer.Thresholds()) {
        self.settings = settings; self.llm = llm; self.thresholds = thresholds
    }

    // MARK: - State

    enum Owner { case handsFree, question, dictation }
    enum Mic { case closed, opening, open }

    struct Recording {
        /// The words still coming in from a recording that is over are not the next one's.
        let id = UUID()
        var owner: Owner
        /// Tishka's hands asked "May I?" while it was being said. A no in it stops them; nothing else of it goes anywhere.
        var asked = false
        /// A no was read in it, and they know.
        var refused = false
        var take: Take<[Float]>
        /// Made when the first frame goes to be transcribed.
        var session: (any TranscriptSession)?
        /// What the recogniser has read so far.
        var words: [String] = []
        /// What it opens is on its way.
        var begun = 0
        /// What was read, and in how many pauses his hands were told of it: each time may cost a request.
        var text = "", pauses = 0
        /// For how long no other word has been read. The last one comes up to 0.6 s after it was said.
        var steady = 0.0
    }

    var mic = Mic.closed
    /// It was lost while it was still opening.
    var lostEarly = false
    /// Its first sound must have come by then.
    var soundDue: Date?
    var recording: Recording?
    /// The room's level, carried from one recording to the next while the microphone stays open.
    var roomNoise: Double?
    /// How long nobody has talked, for the next recording: the end of a dictation is not for hands-free.
    /// Infinite: nobody is known to have.
    var quiet = Double.infinity
    /// The level the island was last told.
    var level = 0.0
    /// When the microphone was lost, lately.
    var losses: [Date] = []

    /// A voice question is being recorded.
    var asking = false
    /// He listens again by himself after reading a reply out loud, so a conversation takes one click.
    var conversing = false
    /// How many questions there have been since a hand last touched the Mac, and when the last of them was.
    var alone = (questions: 0, last: Date.distantPast)
    /// How many utterances in a row the recogniser could not read.
    private var unread = 0
    /// Bumped when hands-free is switched: what the loop was transcribing is dropped.
    private var listenRun = 0
    /// A question being turned into text: until it is, a click has nothing to start and nothing to send.
    private var questionInFlight: (any TranscriptSession)?
    /// What was said last, on its way to becoming text and being acted on.
    private var hearing: Task<Void, Never>?
    /// How many recordings are on that way.
    private(set) var becoming = 0

    /// macOS is asking the user for a permission.
    private var asksAccess = false
    /// The click that needed it, to go on with once it is given. nil: nobody waits for it any more.
    private var whenAllowed: (@MainActor () -> Void)?

    var turn = 0
    /// The reply to the current turn is to be read out loud.
    var spoken = false
    /// Some of it has been.
    var voiced = false
    var replying = false
    var replyDue: Date?
    /// He has sentences to say that are not said yet.
    var speaking = false
    /// He must be done with them by then, whatever the synthesiser reports.
    var speechDue: Date?
    /// What the island was last told of his reading.
    var reading = false
    var quietUntil: Date?
    var splitter = SentenceSplitter()

    var hold: Hold?
    /// Why the last hold could not become a dictation, until one can.
    var refused: VoiceProblem?
    var typing: Task<Void, Never>?
    /// When the dictation key was last tapped, by the key event's time stamp. nil: the next tap is a first one.
    var lastTap: TimeInterval?
    /// Dictations that are over and not typed yet.
    var untyped: [UUID: any TranscriptSession] = [:]
    /// Esc is ours.
    var holdsEscape = false
    var lastTyped: (text: String, app: String?, at: Date)?

    private var jobs: [Int: Task<Void, Never>] = [:]
    private var nextJob = 0
    var scheduled: Date?

    // MARK: - Click-to-talk

    /// The microphone button: ask one question by voice; while one is being recorded, send it now.
    public func talk() {
        guard hold == nil, questionInFlight == nil else { return }   // whatever is said now is meant for the caret; or that click was already taken
        if asking {
            if let current = recording, current.owner == .question {
                questionEnded(current, sendNow: true)
            } else {   // the microphone is still opening: nothing was said
                conversing = false
                endQuestion()
                reconcile()
            }
            return
        }
        guard mayListen(else: { [weak self] in self?.talk() }) else { return }
        conversing = true
        silence()   // talking over him interrupts him
        startQuestion()
        reconcile()
    }

    /// The chat was tucked away, or the user began to type: stop listening to a question, stop talking.
    public func cancel() {
        whenAllowed = nil
        conversing = false
        questionInFlight?.cancel()
        questionInFlight = nil
        endQuestion()
        silence()
    }

    /// Nobody is at the Mac any more: it is locked, dark, asleep, or another user's. He lets go of
    /// the microphone and falls silent, and nothing of it starts again by itself.
    public func leave() {
        // The screen goes dark over a long dictation too, because no hand is at the Mac: what was said is not lost.
        if hold?.latched == true, let current = recording, current.owner == .dictation { dictationEnded(current) }
        endHold()
        setHandsFree(false)
        cancel()
    }

    func startQuestion() {
        asking = true
        effects.chatListening(true)
    }

    func endQuestion() {
        guard asking else { return }
        asking = false
        effects.chatListening(false)
    }

    func questionEnded(_ current: Recording, sendNow: Bool) {
        release(current)
        endQuestion()
        // Six seconds without a word: the conversation is over, and there is nothing to say about it.
        guard let session = current.session, current.take.spoke || sendNow else {
            current.session?.cancel()
            conversing = false
            return reconcile()
        }
        // Only the recogniser heard it: a soft voice, or a television next door. It gets its answer, but with
        // that he stops listening, or the two of them would talk until somebody comes home.
        if !current.take.endpointer.loud, !sendNow { conversing = false }
        questionInFlight = session
        hearing = inTurn(after: hearing, session) { [self] result in
            guard questionInFlight === session else { return }   // cancelled meanwhile: the button may already be on a newer question
            questionInFlight = nil
            heardQuestion(result, in: current)
        }
        reconcile()
    }

    private func heardQuestion(_ result: Result<String, VoiceProblem>, in current: Recording) {
        switch result {
        case .failure(let problem):
            conversing = false
            tell(problem)
        case .success(let heard):
            let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            if wasForHands(text, in: current) { return }
            if NoiseFilter.isNoise(text) {
                conversing = false
                if current.take.spoke { effects.chatNotice(tr("I didn't catch that.", "Не расслышал.")) }
            } else if !send(text) {
                conversing = false
                effects.chatNotice(tr("Still thinking about the last one…", "Ещё думаю над прошлым…"))
            }
        }
    }

    // MARK: - Hands-free

    /// The hands-free shortcut: listen until switched off, or stop.
    public func toggleHandsFree() { setHandsFree(!handsFree) }

    /// Switching it on takes the microphone from a question being recorded; switching it off
    /// drops what was being heard and stops him talking.
    public func setHandsFree(_ on: Bool) {
        guard on != handsFree else { return }
        if on, !mayListen(else: { [weak self] in self?.setHandsFree(true) }) { return }
        handsFree = on
        listenRun += 1
        effects.setHandsFree(on)
        effects.reveal()
        if on {   // one listener at a time: the switch wins over a question being recorded
            conversing = false
            endQuestion()
        } else {
            hearing = nil   // nothing waits for what is dropped
        }
        Log.info("voice: hands-free \(on ? "on" : "off")")
        if on { reconcile() } else { silence() }   // "stop listening" is also "stop talking"
    }

    func handsFreeEnded(_ current: Recording) {
        // A click of noise, or a minute of it: nothing to transcribe, keep listening.
        guard let session = current.session, current.take.spoke else {
            drop(current)
            return reconcile()
        }
        release(current)
        // Listening goes on while this one becomes text: if it turns out to be noise, nothing said meanwhile is lost.
        let listening = listenRun
        hearing = inTurn(after: hearing, session) { [self] in
            if listening == listenRun { heardHandsFree($0, in: current) } else { onlyItsNo($0) }   // it was switched off since
        }
        reconcile()
    }

    private func heardHandsFree(_ result: Result<String, VoiceProblem>, in current: Recording) {
        switch result {
        case .failure(.failed):
            unread += 1   // one utterance that could not be read: keep listening
            if unread == 2 { tell(.failed) }   // but not for ever without a word
        case .failure(let problem):   // nothing will be heard until this is fixed: say so and switch off
            tell(problem)
            setHandsFree(false)
        case .success(let heard):
            unread = 0
            let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            // Said while he is still on the last one, it is for his hands, or goes nowhere without a word.
            if !wasForHands(text, in: current), !NoiseFilter.isNoise(text, overheard: true) { send(text) }
        }
    }

    // MARK: - Plumbing

    /// Everything said becomes text at its own pace, and is acted on in the order it was said.
    func inTurn(after before: Task<Void, Never>?, _ session: any TranscriptSession,
                _ act: @escaping @MainActor (Result<String, VoiceProblem>) async -> Void) -> Task<Void, Never> {
        becoming += 1
        return run { [self] in
            let ended = effects.now()
            let result = await session.finish()
            Log.info("voice: became text in \(Int(effects.now().timeIntervalSince(ended) * 1000)) ms")
            await before?.value
            await act(result)
            becoming -= 1   // a dictation is on its way until it is typed
            reconcile()
        }
    }

    /// Whether a click may open the microphone. If only a permission is missing it is asked for, and `again` runs once it is given:
    /// there may be another one to ask for then.
    private func mayListen(else again: @escaping @MainActor () -> Void) -> Bool {
        whenAllowed = nil
        guard let problem = effects.problem(.listening) else { return true }
        guard let permission = problem.permission else {
            tell(problem)
            return false
        }
        whenAllowed = again
        guard !asksAccess else { return false }
        asksAccess = true
        run { [self] in
            let allowed = await effects.allow(permission)
            asksAccess = false
            guard let again = whenAllowed else { return }
            whenAllowed = nil
            if allowed { again() } else { tell(problem) }
        }
        return false
    }

    func tell(_ problem: VoiceProblem) { effects.chatNotice(problem.notice) }

    @discardableResult func run(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = nextJob
        nextJob += 1
        let job = Task { @MainActor [weak self] in
            await work()
            self?.jobs[id] = nil
        }
        jobs[id] = job
        return job
    }

    /// Everything started so far has run its course. For tests.
    func idle() async {
        while let job = jobs.values.first { await job.value }
    }
}
