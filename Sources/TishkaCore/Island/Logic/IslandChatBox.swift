import Foundation

extension Island {
    /// The chat's coming and going. The brain and the voice fill it in; this decides when it folds.
    struct ChatBox: Equatable {
        /// A reply stays this long after it ended.
        static let lingersFor: TimeInterval = 30
        /// A notice, or a chat with nothing in it, this long. A longer text gets the time to read it.
        static let noticeFor: TimeInterval = 4
        /// Emptying the text field does not fold the chat under the user's fingers.
        static let typingGrace: TimeInterval = 5
        /// A reply is a few paragraphs. Whatever sends more than this is not one.
        static let maxReply = 64_000

        private(set) var shown: ChatSnapshot?
        /// An answer the user tucked away before it had ended. It goes on out of sight, and is there when the chat is opened again.
        private var away: ChatSnapshot?
        /// The chat, wherever it is.
        private var current: ChatSnapshot? {
            get { shown ?? away }
            set { if shown == nil { away = newValue } else { shown = newValue } }
        }
        var isReplying: Bool { current?.replying == true }
        /// An answer is there to be read, out of sight.
        var waits: Bool { away?.replying == false }
        /// When to fold, once nobody is using it. nil: it stays until closed.
        private(set) var foldAt: Date?
        /// There is text in the field.
        private(set) var composing = false
        /// The user has opened it since they last said something: for what comes next, perhaps.
        private(set) var summoned = false
        /// The user has opened it to write in, and has not closed it: it stays, as a mere field when there is nothing more to
        /// read. Also while it is out of sight because he points at something.
        private(set) var isSession = false
        /// Nothing in it but the place for the next words.
        var isResting: Bool {
            guard isSession, !composing, let chat = shown else { return false }
            return !chat.replying && !chat.listening && chat.reply.isEmpty && chat.heard?.isEmpty != false && chat.notice?.isEmpty != false
        }

        mutating func open(typing field: Bool) {
            show()
            if field {
                shown?.typing = true
                (summoned, isSession) = (true, true)
            }
            foldAt = nil
        }

        private mutating func show() {
            shown = current ?? ChatSnapshot()
            away = nil
        }

        /// - Parameter comesBack: he only makes way.
        mutating func close(comesBack: Bool = false) {
            guard var chat = shown else { return }
            let stays = isSession && comesBack
            self = ChatBox()
            isSession = stays
            guard chat.replying else { return }
            chat.typing = false
            chat.listening = false
            away = chat
        }

        /// There again after he has made way. Without the text field, which would take the keyboard from the app the user is in.
        mutating func comeBack(now: Date) {
            guard isSession, shown == nil else { return }
            open(typing: false)
            if !isReplying { foldAt = now.addingTimeInterval(Self.lingersFor) }
        }

        /// The last reply makes way for what the user says next. While it is still on its way the words are for what his
        /// hands are at, because the brain ends a turn before it takes another message: they show, and the reply goes on.
        mutating func heard(_ text: String?) {
            summoned = false
            if isReplying {
                if let text { current?.heard = text }
                return
            }
            open(typing: false)
            shown?.heard = text
            shown?.reply = ""
            shown?.notice = nil
        }

        mutating func listening(_ on: Bool, now: Date) {
            if on {
                // What was on show keeps its time to fold: after every reply he reads aloud the voice
                // listens again by itself, and nobody may have anything to say.
                show()
                shown?.listening = true
            } else if let chat = shown, chat.listening {
                shown?.listening = false
                // Nothing was said, or the words are on their way. Unless a reply begins, or there
                // is an empty chat with its text field to come back to, do not stay open over silence.
                if !chat.replying, foldAt != nil || !chat.typing {
                    let soon = now.addingTimeInterval(Self.noticeFor)
                    foldAt = max(foldAt ?? soon, soon)
                }
            }
        }

        mutating func replyBegan() {
            summoned = false
            open(typing: false)
            shown?.reply = ""
            shown?.notice = nil
            shown?.replying = true
        }

        mutating func reply(appending text: String) {
            guard let chat = current, chat.replying, chat.reply.utf8.count < Self.maxReply else { return }
            current?.reply += text.prefix(Self.maxReply)
            current?.notice = nil
        }

        /// - Returns: whether an answer now waits out of sight to be read.
        mutating func replyEnded(stopped: Bool, now: Date) -> Bool {
            guard let chat = current, chat.replying else { return false }
            current?.replying = false
            current?.stopped = stopped
            if shown != nil {   // stopped before his first word, he leaves the field for another try
                foldAt = now.addingTimeInterval(chat.reply.isEmpty && !chat.typing ? Self.noticeFor : Self.lingersFor)
            } else if chat.reply.isEmpty { away = nil }
            return away != nil
        }

        /// He has stopped reading aloud: the reply stays its half minute from his last word.
        mutating func readOut(now: Date) {
            guard foldAt != nil, shown?.notice == nil else { return }
            foldAt = now.addingTimeInterval(Self.lingersFor)
        }

        /// Shown in a reply's place, so never over the words of one that is on its way. Until the
        /// first of them there is nothing to hide.
        mutating func notice(_ text: String, now: Date) {
            open(typing: false)
            if let chat = shown, chat.replying {
                if chat.reply.isEmpty { shown?.notice = text }
                return
            }
            shown?.notice = text
            foldAt = now.addingTimeInterval(max(Self.noticeFor, Double(text.count) / 15))
        }

        mutating func compose(_ on: Bool, now: Date) {
            guard shown != nil else { return }
            composing = on
            if !on, let fold = foldAt { foldAt = max(fold, now.addingTimeInterval(Self.typingGrace)) }
        }

        /// Fold, or in a session clear away the words, when it is time and nobody is using it: `held` is the pointer on the island, or his voice.
        /// Returns when to look again.
        mutating func advance(held: Bool, now: Date) -> Date? {
            foldAt = foldAt?.within(Self.lingersFor, of: now)
            guard let chat = shown, let fold = foldAt, !held, !composing, !chat.listening, !chat.replying else { return nil }
            if now >= fold {
                guard isSession else { close(); return nil }
                shown?.heard = nil
                shown?.notice = nil
                shown?.reply = ""
                foldAt = nil
                return nil
            }
            return fold
        }
    }
}
