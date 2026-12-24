import Foundation

// A turn of the conversation: what was heard goes to the chat (or answers Tishka's hands), and
// the reply is read out loud as it arrives, one sentence after another.
extension VoiceFlow {
    /// A spoken yes or no answers Tishka's hands while they ask, instead of going to the chat. A no
    /// always counts: stopping is safe. A yes counts only if every sound of it came after the
    /// question had been up for a moment, and nothing of it was cut off: words on their way out as
    /// the question appeared were meant for somebody else, and approve nothing.
    func answered(_ text: String, in current: Recording) -> Bool {
        guard let from = yesCountsFrom, let yes = VoiceAnswer.parse(text), !yes || (current.since >= from && current.take.whole) else { return false }
        effects.answerConfirm(yes)
        return true
    }

    /// The same moment at which the island begins to take Allow. nil: his hands ask nothing.
    var yesCountsFrom: Date? { effects.confirmAsked()?.addingTimeInterval(Island.QuestionCard.armsAfter) }

    /// False when the chat is busy with another turn. The chat echoes what it accepts by itself.
    @discardableResult func send(_ text: String) -> Bool {
        guard !effects.chatBusy() else { return false }
        let text = String(text.prefix(Self.chatLimit))
        turn += 1
        let turn = self.turn
        spoken = settings().speak
        voiced = false
        splitter = SentenceSplitter()
        replying = true
        replyDue = effects.now().addingTimeInterval(Self.replyWait)
        effects.send(text, { [weak self] in self?.replyText($0, turn: turn) }, { [weak self] in self?.replyEnded(turn: turn) })
        return true
    }

    private func replyText(_ piece: String, turn: Int) {
        guard turn == self.turn, spoken, let sentence = splitter.feed(piece) else { return }
        speak(sentence)
    }

    private func replyEnded(turn: Int) {
        guard turn == self.turn else { return }
        replying = false
        replyDue = nil
        if spoken, let rest = splitter.flush() { speak(rest) }
        yourTurn()
        reconcile()
    }

    private func speak(_ sentence: String) {
        effects.say(sentence)
        voiced = true
        speaking = true
        // Longer than any voice takes. Bytes, because a script with a character for a syllable has
        // more of them; and a second for whatever is no letter: numbers and addresses are read out in words.
        let longest = 0.15 * Double(sentence.utf8.count) + Double(sentence.filter { !$0.isLetter }.count)
        speechDue = (speechDue ?? effects.now().addingTimeInterval(5)).addingTimeInterval(longest)
        reconcile()   // nothing listens while he talks: the microphone would hear him
    }

    /// The synthesiser has said everything it was given (the shell calls this).
    public func speechEnded() {
        guard speaking else { return }
        speaking = false
        speechDue = nil
        quietUntil = effects.now().addingTimeInterval(Self.afterSpeech)
        yourTurn()
        reconcile()
    }

    /// A reply was read out to the end: in a conversation it is the user's turn again, without a click.
    private func yourTurn() {
        guard conversing, spoken, voiced, !replying, !speaking, !asking, !handsFree, hold == nil, effects.chatOpen() else { return }
        spoken = false
        startQuestion()
    }

    var awaitingReply: Bool { replyDue.map { effects.now() < $0 } ?? false }

    /// Stop talking at once; the rest of the reply in progress stays unspoken.
    public func silence() {
        spoken = false
        splitter = SentenceSplitter()
        effects.stopSpeaking()
        speechDue = nil
        if speaking {
            speaking = false
            quietUntil = effects.now().addingTimeInterval(Self.afterSpeech)
        }
        reconcile()
    }
}
