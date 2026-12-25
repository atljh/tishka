import Foundation

// A turn of the conversation: what was heard goes to the chat (or stops Tishka's hands), and
// the reply is read out loud as it arrives, one sentence after another.
extension VoiceFlow {
    /// What is said while Tishka's hands ask "May I?" does not go to the chat, and nothing answers
    /// it. A no in it stops them: also one that began before they asked, or was meant for the
    /// question before; and what it says beside the no is for them too. Nothing said can let them go on (`VoiceAnswer`).
    func wasForHands(_ text: String, in current: Recording) -> Bool {
        let pending = effects.confirmPending()
        if pending, VoiceAnswer.isNo(text) {
            effects.cancelConfirm()
            if VoiceAnswer.saysMore(text) { _ = effects.interject(text) }
        }
        return pending || current.asked
    }

    /// While the chat is busy with a turn it is for his hands, if they are at work. False: it was for nobody.
    /// The chat echoes what it accepts by itself.
    @discardableResult func send(_ text: String) -> Bool {
        let text = String(text.prefix(Self.chatLimit))
        if effects.chatBusy() {
            guard effects.interject(text) else { return false }
            if replying { spoken = settings().speak && !asking && !dictating }   // a click to say it had silenced the reply
            return true
        }
        turn += 1
        let turn = self.turn
        spoken = settings().speak && !asking && !dictating   // it took a while to become text: he does not talk into what is being said by now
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
