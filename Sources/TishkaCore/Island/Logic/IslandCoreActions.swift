import Foundation

extension Island.Core {
    /// What the user did to the island.
    mutating func handle(_ action: IslandAction, now: Date) {
        switch action {
        case .hover(let on):
            reveal.hover(on, now: now)
            return   // the pointer passing by is not worth stirring for
        case .tapBar:
            if chat.shown?.typing == true { tuckChatAway() } else { chat.open(typing: true) }
        case .openTile(let id):
            openTile(id, now: now)
        case .dismissTile(let id):
            if shown.contains(where: { $0.id == id }) { sessions.dismiss(id, now: now) } else { cards.dismiss(id) }
        case .openQuestion:
            openQuestion()
        case .answer(let approved):
            answer(approved, now: now)
        case .stopWork:
            effects.append(.stopHands)
        case .sendChat(let text):
            // What the field takes, and no more: the brain gets a question, not a file.
            guard let text = Island.Text.clamp(text, Self.longestChat) else { return }
            chat.heard(Island.Text.clamp(text, Island.Text.question))
            chat.compose(false, now: now)
            effects.append(.sendChat(text))
        case .typing(let on):
            chat.compose(on, now: now)
        case .talk:
            effects.append(.talk)
        case .closeChat:
            tuckChatAway()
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
        chat.close()
    }

    /// A click on a row: the session comes forward and counts as seen, the meeting is joined, the song toggles.
    private mutating func openTile(_ id: String, now: Date) {
        if let session = shown.first(where: { $0.id == id && $0.hasTile }) {
            // The card is the first in line's: only that one's tile folds it or brings it back.
            let onTop = Island.Sessions.waiting(shown).first?.id == id
            if session.isHands {
                switch session.asked?.kind {
                case .setup(let state)?:
                    effects.append(.openPermissions(state))
                    if onTop { card.acknowledge() }
                case .confirm?, .notice?:
                    if onTop { card.reopen(now: now) }   // nothing to bring forward: show what he asked again
                case .open?, nil:
                    if session.resting, let app = session.project { effects.append(.focusApp(app)) }
                }
            } else {
                if onTop { card.acknowledge() }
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
    private mutating func openQuestion() {
        guard let top = Island.Sessions.waiting(shown).first, let asked = top.asked else { return }
        switch asked.kind {
        case .open: effects.append(.focusSession(top.id, app: top.app))
        case .setup(let state): effects.append(.openPermissions(state))
        case .confirm, .notice: return   // answered with its own buttons, or on the screen
        }
        card.acknowledge()
        sessions.seen(top.id)
    }

    /// Allow or Cancel. Counts once, only while the request stands, and Allow only once the card has been up a moment.
    private mutating func answer(_ approved: Bool, now: Date) {
        guard let top = Island.Sessions.waiting(shown).first, let asked = top.asked,
              let confirm = Island.QuestionCard.answerable(asked, approving: approved, now: now) else { return }
        sessions.answered(top.id)
        card.quiet()
        effects.append(.answerConfirm(confirm.id, approved))
    }
}
