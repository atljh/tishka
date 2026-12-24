import Foundation

extension Island {
    /// What the island asks of the world. `Island` carries these out once its own state is settled,
    /// so a feature that calls straight back in finds everything in order.
    enum Effect: Equatable {
        case focusSession(String, app: String?)
        case focusApp(String)
        case openURL(String)
        case openPermissions(SetupState)
        case answerConfirm(String, Bool)
        case sendChat(String)
        case chime(Chime)
        case holdConfirmKeys(Bool)
        case stopHands, talk, cancelVoice, stopHandsFree, toggleMusic, showMenu
    }

    /// Everything the island knows, as one value, and every rule about what follows from an
    /// event, an action or the passing of time (docs/DESIGN.md, "The island's rules").
    /// It has no clock and calls nothing: `Island` passes `now` in and carries `effects` out.
    struct Core {
        /// He dozes off this long after the last thing that happened.
        static let dozesAfter: TimeInterval = 300
        /// The camera goes off again, whatever asked for it.
        static let longestMirror: TimeInterval = 60
        /// What the text field takes.
        static let longestChat = 4000

        var showSessions = true
        var sessions = Sessions()
        var card = QuestionCard()
        var mood = MoodQueue()
        var messages = Messages()
        var cards = Cards()
        var reveal = Reveal()
        var chat = ChatBox()
        var work: WorkStatus?
        var handsFree = false
        /// He reads a reply aloud.
        var speaking = false
        var dictatingSince: Date?
        var mirrorUntil: Date?
        var stirredAt = Date.distantPast
        /// What to do in the world, in order. `Island` empties it.
        var effects: [Effect] = []

        /// The sessions that may show, least recently active first.
        var shown: [Session] { sessions.shown(showSessions) }
        /// A coding session is working, whether it has a tile or not.
        var anySessionWorking: Bool { showSessions && sessions.all.contains { !$0.isHands && $0.working } }

        // MARK: Events

        mutating func post(_ event: IslandEvent, now: Date) {
            guard let id = event.session, !id.isEmpty, id != SessionID.ambient else {
                // Nobody's: a nudge, a dance.
                say(event.text, meta: event.meta, icon: event.icon, mood: event.mood, now: now)
                celebrate(event.mood, turnEnded: event.turnEnded)
                stirredAt = now
                return
            }
            guard id.utf8.count <= 256, showSessions || id == SessionID.hands,
                  let outcome = sessions.apply(event, id: id, now: now) else { return }
            switch outcome.question {
            case .new:
                card.open(now: now)
                effects.append(.chime(.needsYou))
            case .updated:
                card.reopen(now: now)
            case .none:
                break
            }
            if let turn = outcome.turn {
                celebrate(turn, turnEnded: true)
                if id == SessionID.hands {
                    say(event.text, meta: event.meta, icon: event.icon, mood: turn, now: now)
                } else {
                    let name = outcome.name
                    say(turn == .done ? tr("\(name) · Done", "\(name) · Готово") : tr("\(name) · Stopped", "\(name) · Остановлено"),
                        mood: turn, now: now)
                }
            } else if event.mood == .dance {
                celebrate(.dance, turnEnded: false)
            }
            stirredAt = now
        }

        /// A line for the status line, if there is anything in it.
        private mutating func say(_ text: String?, meta: String? = nil, icon: LineIcon? = nil, mood: Mood?, now: Date) {
            guard let text = Text.clamp(text, Text.line) else { return }
            messages.say(.init(text: text, meta: Text.clamp(meta, Text.meta), icon: icon, mood: mood, at: now))
        }

        /// The moment a finished turn, a failed one or a dance gets, with its chime.
        /// A tool that failed in the middle of a turn gets neither.
        private mutating func celebrate(_ mood: Mood?, turnEnded: Bool) {
            switch mood {
            case .done:
                self.mood.push(.done)
                effects.append(.chime(.done))
            case .failed where turnEnded:
                self.mood.push(.failed)
                effects.append(.chime(.failed))
            case .dance:
                self.mood.push(.dance)
            default:
                break
            }
        }

        // MARK: From the features

        mutating func setWork(_ status: WorkStatus?, now: Date) {
            work = status.map {
                WorkStatus(doing: Text.clamp($0.doing, Text.line) ?? "", task: Text.clamp($0.task, Text.line) ?? "", step: max(0, $0.step))
            }
            stirredAt = now
        }

        mutating func setDictating(_ on: Bool, now: Date) {
            guard on != (dictatingSince != nil) else { return }
            dictatingSince = on ? now : nil
            stirredAt = now
        }

        /// The mirror shows for `seconds`. A second request while it shows changes nothing: the camera always goes off.
        mutating func cameraCheck(for seconds: TimeInterval, now: Date) {
            guard mirrorUntil == nil, seconds.isFinite, seconds > 0 else { return }
            mirrorUntil = now.addingTimeInterval(min(seconds, Self.longestMirror))
        }

        /// Ignored once the chat has been tucked away: a reply does not open it again halfway.
        mutating func chatReply(appending text: String, now: Date) {
            guard chat.shown?.replying == true else { return }
            chat.reply(appending: text)
            // He keeps moving while he talks, without a note for every word.
            if now >= stirredAt.addingTimeInterval(1) { stirredAt = now }
        }

        // MARK: Time

        /// Apply everything that is due by `now`. Returns the next moment something is.
        mutating func advance(to now: Date) -> Date? {
            var soon = Soonest(now: now)
            sessions.prune(now: now)
            soon.add(cards.prune(now: now))
            if let until = mirrorUntil {
                if now >= until { mirrorUntil = nil } else { soon.add(until) }
            }
            soon.add(reveal.advance(now: now))
            let held = reveal.isOn(now)
            let waiting = Sessions.waiting(shown)
            soon.add(card.advance(top: waiting.first, held: held, now: now, effects: &effects))
            soon.add(chat.advance(held: held, now: now))
            let cardOpen = card.isOpen(waiting.first?.asked, now: now) || work != nil || chat.shown != nil
            soon.add(messages.advance(canShow: !cardOpen && dictatingSince == nil, now: now))

            let base = baseMood(waiting: !waiting.isEmpty, now: now)
            soon.add(mood.advance(base: base, now: now))
            if base == .idle { soon.add(stirredAt.addingTimeInterval(Self.dozesAfter)) }
            for session in sessions.all { soon.add(session.expires) }
            return soon.date
        }

        /// What he is doing, going by the state alone.
        private func baseMood(waiting: Bool, now: Date) -> Mood {
            if waiting { return .needsYou }
            if chat.shown?.listening == true || dictatingSince != nil { return .listening }
            if work != nil || chat.shown?.replying == true || shown.contains(where: { $0.hasTile && $0.working }) { return .working }
            return now >= stirredAt.addingTimeInterval(Self.dozesAfter) ? .sleep : .idle
        }
    }
}
