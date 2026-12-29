import Foundation

extension Island.Core {
    /// What the user did to the island.
    mutating func handle(_ action: IslandAction, now: Date) {
        switch action {
        case .hover(let on):
            reveal.hover(on, now: now)
            return   // the pointer passing by is not worth stirring for
        case .tapBar:
            if chat.shown?.typing == true { tuckChatAway() } else { openChat(typing: true) }
        case .openTile(let id):
            openTile(id, now: now)
        case .dismissTile(let id):
            if shown.contains(where: { $0.id == id }) { sessions.dismiss(id, now: now) } else { cards.dismiss(id) }
        case .openQuestion:
            openQuestion(now: now)
        case .answer(let approved):
            answer(approved, now: now)
        case .stopWork:
            effects.append(.stopHands)
        case .sendChat(let text):
            // What the field takes, and no more: the brain gets a question, not a file. Whether it
            // takes it, the brain says (`chatHeard`): until then the reply on screen is none the worse.
            guard let text = Island.Text.clamp(text, Self.longestChat) else { return }
            chat.compose(false, now: now)
            // Typed under his question, a yes or a no is the answer to it: typing takes a hand, as a click does.
            if let approved = Island.QuestionCard.typed(text), answer(approved, now: now), approved || !VoiceAnswer.saysMore(text) { break }
            effects.append(.sendChat(text))
        case .stopReply:
            effects += [.cancelVoice, .stopReply]   // neither another word, nor one more read out loud
        case .typing(let on):
            if on, chat.shown?.listening == true {   // the user would rather type it
                chat.listening(false, now: now)
                effects.append(.cancelVoice)
            }
            chat.compose(on, now: now)
        case .talk:
            effects.append(.talk)
        case .closeChat:
            tuckChatAway()
        case .escape:
            if work == nil { tuckChatAway() }   // twice, it stops his hands: the first one must not close the chat on the way
        case .switchVoice:
            effects.append(.switchVoice)
        case .stopHandsFree:
            effects.append(.stopHandsFree)
        case .menu:
            effects.append(.showMenu)
            return
        }
        stirredAt = now
    }

    /// The chat goes, and with it whatever was being recorded or said.
    private mutating func tuckChatAway() {
        effects.append(.cancelVoice)
        if chat.isSession { effects.append(.session(false)) }
        chat.close()
    }

    /// A click on a row: the session comes forward and counts as seen, the meeting is joined, the song toggles.
    private mutating func openTile(_ id: String, now: Date) {
        if id == SessionID.others {
            reveal.toggleOthers(now: now)
        } else if let session = shown.first(where: { $0.id == id && $0.hasTile }) {
            if session.isHands {
                switch session.asked?.kind {
                case .setup(let state)?:
                    effects.append(.openPermissions(state))
                    sessions.asked(id) { $0.acknowledge() }
                case .confirm?, .notice?:   // nothing to bring forward: show what he asked again
                    sessions.asked(id) { $0.open(for: Island.QuestionCard.opensFor, now: now) }
                case .open?, nil:
                    if session.resting, let app = session.project { effects.append(.focusApp(app)) }
                }
            } else {
                sessions.asked(id) { $0.acknowledge() }
                if session.asked == nil, session.badge?.kind == .pr, let link = session.badge?.url {
                    effects.append(.openURL(link))
                } else {
                    effects.append(.focusSession(session.id, app: session.app))
                }
            }
            sessions.seen(id)
        } else if let card = cards.shown.first(where: { $0.id == id }) {
            switch card.kind {
            case .meeting:
                if let link = card.url { effects.append(.openURL(link)) }
            case .music:
                effects.append(.toggleMusic)
            case .focus:
                guard card.at == nil else { return }   // the timer still runs: nothing to open
                // "Held back": say what was held, then the tile has done its job.
                for line in card.held.suffix(Island.Messages.cap) { messages.say(.init(text: line, at: now)) }
                cards.dismiss(id)
            }
        }
    }

    /// The question's own button: bring its session forward, or open the settings hands needs.
    private mutating func openQuestion(now: Date) {
        guard let top = Island.Sessions.waiting(shown, now: now).first, let asked = top.asked else { return }
        switch asked.kind {
        case .open: effects.append(.focusSession(top.id, app: top.app))
        case .setup(let state): effects.append(.openPermissions(state))
        case .confirm, .notice: return   // answered with its own buttons, or on the screen
        }
        sessions.asked(top.id) { $0.acknowledge() }
        sessions.seen(top.id)
    }

    /// Allow or Cancel. Counts once, only while the request stands, and Allow only once the card has been up a moment.
    /// - Returns: whether it counted.
    @discardableResult private mutating func answer(_ approved: Bool, now: Date) -> Bool {
        guard let top = Island.Sessions.waiting(shown, now: now).first, let asked = top.asked,
              let confirm = Island.QuestionCard.answerable(asked, approving: approved, now: now) else { return false }
        sessions.asked(top.id) { $0.answered = true }
        effects.append(.answerConfirm(confirm.id, approved))
        return true
    }
}
