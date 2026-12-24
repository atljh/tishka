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
    /// The room still rings for a moment after he stops talking: hands-free starts listening
    /// only then, so he never takes his own last word for an answer.
    static let afterSpeech: TimeInterval = 0.3
    /// The system hands over what the microphone hears in pieces of about this length, so that is
    /// about how old a frame is when it arrives.
    // ponytail: goes by when a frame arrives, not by when it was heard; what waits in the framer, a
    // busy main actor or a Bluetooth headset can make it older by another tenth of a second or
    // two. The tap is told the exact time (AVAudioTime): send it along with the frame if that
    // ever matters.
    static let frameAge: TimeInterval = 0.1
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
        var id: Int
        var owner: Owner
        /// What is in it was said after this moment; long ago for one that is not in one piece.
        var since: Date
        var take: Take<[Float]>
        /// Made when the first frame goes to be transcribed.
        var session: (any TranscriptSession)?
        /// What the recogniser has read so far.
        var words: [String] = []
    }

    var mic = Mic.closed
    var recording: Recording?
    var recordings = 0
    /// The room's level, carried from one recording to the next while the microphone stays open.
    var roomNoise: Double?
    /// Whether somebody was in the middle of a sentence as the last recording was let go of, for
    /// one that follows it at once: the end of a dictation is not for hands-free. nil: nobody knows.
    var amid: Bool?
    /// The level the island was last told.
    var level = 0.0
    /// When the microphone was lost, lately.
    var losses: [Date] = []

    /// A voice question is being recorded.
    var asking = false
    /// He listens again by himself after reading a reply out loud, so a conversation takes one click.
    var conversing = false
    /// Bumped when a question still being transcribed is no longer wanted.
    private var questionEpoch = 0
    /// Bumped when hands-free is switched: what the loop was transcribing is dropped.
    private var listenRun = 0
    /// A question being turned into text: until it is, a click has nothing to start and nothing to send.
    private var questionInFlight: (any TranscriptSession)?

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
    var lastTyped: (text: String, app: String?, at: Date)?

    private var jobs: [Int: Task<Void, Never>] = [:]
    private var nextJob = 0
    var scheduled: Date?

    // MARK: - Click-to-talk

    /// The microphone button: ask one question by voice; while one is being recorded, send it now.
    public func talk() {
        guard hold?.armed != true, questionInFlight == nil else { return }   // dictation has the microphone; or that click was already taken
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
        if let problem = effects.problem(.listening) { return tell(problem) }
        conversing = true
        silence()   // talking over him interrupts him
        startQuestion()
        reconcile()
    }

    /// The chat was tucked away, or the user began to type: stop listening to a question, stop talking.
    public func cancel() {
        conversing = false
        questionEpoch += 1
        questionInFlight?.cancel()
        questionInFlight = nil
        endQuestion()
        silence()
    }

    /// Nobody is at the Mac any more: it is locked, dark, asleep, or another user's. He lets go of
    /// the microphone and falls silent, and nothing of it starts again by itself.
    public func leave() {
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
        let epoch = questionEpoch
        questionInFlight = session
        run { [self] in
            let result = await session.finish()
            guard epoch == questionEpoch else { return }   // cancelled meanwhile: the button may already be on a newer question
            questionInFlight = nil
            heardQuestion(result, in: current)
            reconcile()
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
            if NoiseFilter.isNoise(text) {
                conversing = false
                if current.take.spoke { effects.chatNotice(tr("I didn't catch that.", "Не расслышал.")) }
            } else if !answered(text, in: current), !send(text) {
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
        if on, let problem = effects.problem(.listening) { return tell(problem) }
        handsFree = on
        listenRun += 1
        effects.setHandsFree(on)
        effects.reveal()
        if on {   // one listener at a time: the switch wins over a question being recorded
            conversing = false
            endQuestion()
        }
        Log.info("voice: hands-free \(on ? "on" : "off")")
        if on { reconcile() } else { silence() }   // "stop listening" is also "stop talking"
    }

    func handsFreeEnded(_ current: Recording) {
        release(current)
        // A click of noise, or a minute of it: nothing to transcribe, keep listening.
        guard let session = current.session, current.take.spoke else {
            current.session?.cancel()
            return reconcile()
        }
        // Listening goes on while this one becomes text: if it turns out to be noise, nothing said meanwhile is lost.
        let listening = listenRun
        run { [self] in
            let result = await session.finish()
            if listening == listenRun { heardHandsFree(result, in: current) }
            reconcile()
        }
        reconcile()
    }

    private func heardHandsFree(_ result: Result<String, VoiceProblem>, in current: Recording) {
        switch result {
        case .failure(.failed):
            break   // one utterance that could not be read: keep listening
        case .failure(let problem):   // nothing will be heard until this is fixed: say so and switch off
            tell(problem)
            setHandsFree(false)
        case .success(let heard):
            let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
            // While he is still on the last one, only an answer to "May I?" counts. A chat busy
            // with someone else's turn drops the utterance without a word: nothing to wait for.
            if !NoiseFilter.isNoise(text, overheard: true), !answered(text, in: current), !awaitingReply { send(text) }
        }
    }

    // MARK: - Plumbing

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
