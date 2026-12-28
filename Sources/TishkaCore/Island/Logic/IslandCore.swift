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
        case stopHands, stopReply, talk, cancelVoice, stopHandsFree, toggleMusic, showMenu
        case session(Bool), switchVoice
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
        /// He shows the user something on the screen, and the chat was put away for that before its answer had come.
        var pointing = false, chatMadeWay = false
        var handsFree = false
        /// He reads a reply aloud.
        var speaking = false
        var dictatingSince: Date?
        var dictated: DictationSnapshot?
        var mirrorUntil: Date?
        var stirredAt = Date.distantPast
        /// What to do in the world, in order. `Island` empties it.
        var effects: [Effect] = []

        /// The sessions that may show, least recently active first.
        var shown: [Session] { sessions.shown(showSessions) }
        /// A coding session is working, whether it has a tile or not.
        func anySessionWorking(at now: Date) -> Bool { showSessions && sessions.all.contains { !$0.isHands && $0.working(at: now) } }

        // MARK: Events

        mutating func post(_ event: IslandEvent, now: Date) {
            guard let id = event.session, !id.isEmpty, id != SessionID.ambient else {
                // Nobody's: a nudge, a dance.
                say(event.text, meta: event.meta, icon: event.icon, mood: event.mood, now: now)
                celebrate(event.mood, turnEnded: event.turnEnded)
                stirredAt = now
                return
            }
            guard Session.mayBeCalled(id), showSessions || id == SessionID.hands,
                  let outcome = sessions.apply(event, id: id, now: now) else { return }
            if id == SessionID.hands { messages.forgetHands() }
            if outcome.asks {
                effects.append(.chime(.needsYou))
                // Its own card, or that of whoever goes first: it comes up again when somebody joins behind them.
                if let first = Sessions.waiting(shown, now: now).first {
                    sessions.asked(first.id) { $0.open(for: QuestionCard.opensFor, now: now) }
                }
            }
            if let turn = outcome.turn {
                celebrate(turn, turnEnded: true)
                if id == SessionID.hands {
                    // In an open chat his answer follows, and the line would come only once that has been read and has folded.
                    if chat.shown == nil { say(event.text, meta: event.meta, icon: event.icon, mood: turn, hands: true, now: now) }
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
        private mutating func say(_ text: String?, meta: String? = nil, icon: LineIcon? = nil, mood: Mood?, hands: Bool = false, now: Date) {
            guard let text = Text.clamp(text, Text.line) else { return }
            messages.say(.init(text: text, meta: Text.clamp(meta, Text.meta), icon: icon, mood: mood, at: now, hands: hands))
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

        mutating func openChat(typing: Bool) {
            if typing, !chat.isSession { effects.append(.session(true)) }
            chat.open(typing: typing)
        }

        mutating func show(sessions on: Bool) {
            showSessions = on
            if !on { sessions.loseTrack() }
        }

        mutating func setWork(_ status: WorkStatus?, now: Date) {
            work = status.map {
                WorkStatus(doing: Text.clamp($0.doing, Text.line) ?? "", task: Text.clamp($0.task, Text.line) ?? "", step: max(0, $0.step))
            }
            stirredAt = now
        }

        /// What he points at may be under the chat, so it goes out of sight, unless the user is writing or about to: the
        /// letters would go to the app. If he ends with words instead, they come back to where the user asked; and what he
        /// has said beside the last ring is there to be read once that has gone.
        mutating func setPointing(_ on: Bool, now: Date) {
            pointing = on
            if on, let open = chat.shown, !chat.composing, !chat.summoned, !open.listening {
                chatMadeWay = chatMadeWay || open.replying
                chat.close(comesBack: true)
            } else if !on {
                chat.comeBack(now: now)
                if chatMadeWay, work != nil { chat.open(typing: false) } else if chatMadeWay, chat.waits { answerIsReady(now: now) }
                chatMadeWay = false
            }
        }

        private mutating func answerIsReady(now: Date) { say(tr("The answer is ready", "Ответ готов"), icon: .check, mood: nil, now: now) }

        /// Another session's question does not unfold over what he points at, where the user is just about to press: it waits
        /// in its line, or comes with the pointer. One of his own hands does.
        func unfolds(_ session: Session?, at now: Date) -> Bool {
            QuestionCard.isOpen(session?.asked, now: now) && (!pointing || session?.isHands == true || reveal.isOn(now))
        }

        /// The working view. While he points at something it comes with the pointer, or with the chat, and not by itself.
        func workShown(at now: Date) -> WorkStatus? { pointing && chat.shown == nil && !reveal.isOn(now) ? nil : work }

        /// The chat has something to say or to hear. An empty field that only stays keeps nobody's line back.
        var chatShown: Bool { chat.shown != nil && !chat.isResting }

        /// In a talk without hands he listens again and again by himself: the orange dot says so, and is enough while he points.
        mutating func chatListening(_ on: Bool, now: Date) {
            guard !on || !pointing || !handsFree || chat.shown != nil else { return }
            chat.listening(on, now: now)
        }

        mutating func setSpeaking(_ on: Bool, now: Date) {
            guard on != speaking else { return }
            speaking = on
            if !on { chat.readOut(now: now) }
            stirredAt = now
        }

        mutating func setDictating(_ on: Bool, now: Date) {
            guard on != (dictatingSince != nil) else { return }
            dictatingSince = on ? now : nil
            dictated = nil
            stirredAt = now
        }

        mutating func dictated(_ text: String, stays: Bool) {
            guard dictatingSince != nil else { return }
            let text = Text.tail(text)
            dictated = text.isEmpty && !stays ? nil : DictationSnapshot(text: text, stays: stays)
        }

        /// The mirror shows for `seconds`. A second request while it shows changes nothing: the camera always goes off.
        mutating func cameraCheck(for seconds: TimeInterval, now: Date) {
            guard mirrorUntil == nil, seconds.isFinite, seconds > 0 else { return }
            mirrorUntil = now.addingTimeInterval(min(seconds, Self.longestMirror))
        }

        mutating func chatReplyBegan() {
            chatMadeWay = false
            chat.replyBegan()
        }

        /// Once the chat has been tucked away the reply goes on out of sight: it does not open it again halfway.
        mutating func chatReply(appending text: String, now: Date) {
            guard chat.isReplying else { return }
            chat.reply(appending: text)
            // He keeps moving while he talks, without a note for every word.
            if chat.shown != nil, now >= stirredAt.addingTimeInterval(1) { stirredAt = now }
        }

        mutating func chatReplyEnded(stopped: Bool, now: Date) {
            if chat.replyEnded(stopped: stopped, now: now), !chatMadeWay { answerIsReady(now: now) }
        }

        // MARK: Time

        /// Apply everything that is due by `now`. Returns the next moment something is.
        mutating func advance(to now: Date) -> Date? {
            var soon = Soonest(now: now)
            soon.add(sessions.prune(now: now))
            soon.add(cards.prune(now: now))
            stirredAt = min(stirredAt, now)
            mirrorUntil = mirrorUntil?.within(Self.longestMirror, of: now)
            if let until = mirrorUntil {
                if now >= until { mirrorUntil = nil } else { soon.add(until) }
            }
            soon.add(reveal.advance(now: now))
            let held = reveal.isOn(now)
            var first: Session?, asked: Asked?, due: Date?
            repeat {   // a card that folds for the last time makes way for the next in the same moment
                first = Sessions.waiting(shown, now: now).first
                asked = first?.asked
                due = card.advance(top: &asked, held: held, now: now, effects: &effects)
                if let first, let asked { sessions.asked(first.id) { $0 = asked } }
            } while Sessions.waiting(shown, now: now).first?.id != first?.id
            soon.add(due)
            soon.add(chat.advance(held: held || speaking, now: now))
            let cardOpen = unfolds(Sessions.waiting(shown, now: now).first, at: now) || workShown(at: now) != nil || chatShown
            soon.add(messages.advance(canShow: !cardOpen && dictatingSince == nil, now: now))

            let base = baseMood(waiting: first != nil, now: now)
            soon.add(mood.advance(base: base, now: now))
            if base == .idle, !speaking { soon.add(stirredAt.addingTimeInterval(Self.dozesAfter)) }
            return soon.date
        }

        /// What he is doing, going by the state alone.
        private func baseMood(waiting: Bool, now: Date) -> Mood {
            if waiting { return .needsYou }
            if chat.shown?.listening == true || dictatingSince != nil { return .listening }
            if work != nil || chat.isReplying || shown.contains(where: { $0.hasTile && $0.working(at: now) }) { return .working }
            return !speaking && now >= stirredAt.addingTimeInterval(Self.dozesAfter) ? .sleep : .idle
        }
    }
}
