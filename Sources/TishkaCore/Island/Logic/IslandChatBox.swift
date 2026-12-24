import Foundation

extension Island {
    /// The chat's coming and going. The brain and the voice fill it in; this decides when it folds.
    struct ChatBox: Equatable {
        /// A reply stays this long after it ended.
        static let lingersFor: TimeInterval = 30
        /// A notice, or a chat with nothing in it, this long.
        static let noticeFor: TimeInterval = 4
        /// Emptying the text field does not fold the chat under the user's fingers.
        static let typingGrace: TimeInterval = 5
        /// A reply is a few paragraphs. Whatever sends more than this is not one.
        static let maxReply = 64_000

        private(set) var shown: ChatSnapshot?
        /// When to fold, once nobody is using it. nil: it stays until closed.
        private(set) var foldAt: Date?
        /// There is text in the field.
        private(set) var composing = false

        mutating func open(typing field: Bool) {
            var chat = shown ?? ChatSnapshot()
            if field { chat.typing = true }
            shown = chat
            foldAt = nil
        }

        mutating func close() { self = ChatBox() }

        mutating func heard(_ text: String?) {
            open(typing: false)
            shown?.heard = text
            shown?.reply = ""
            shown?.notice = nil
            shown?.replying = false
        }

        mutating func listening(_ on: Bool, now: Date) {
            if on {
                open(typing: false)
                shown?.listening = true
            } else if let chat = shown, chat.listening {
                shown?.listening = false
                // Nothing was said, or the words are on their way. Unless a reply begins, or there
                // is a text field to come back to, do not stay open over silence.
                if !chat.typing, !chat.replying {
                    let soon = now.addingTimeInterval(Self.noticeFor)
                    foldAt = max(foldAt ?? soon, soon)
                }
            }
        }

        mutating func replyBegan() {
            open(typing: false)
            shown?.reply = ""
            shown?.notice = nil
            shown?.replying = true
        }

        mutating func reply(appending text: String) {
            guard let chat = shown, chat.replying, chat.reply.utf8.count < Self.maxReply else { return }
            shown?.reply += text.prefix(Self.maxReply)
        }

        mutating func replyEnded(now: Date) {
            guard let chat = shown, chat.replying else { return }
            shown?.replying = false
            foldAt = now.addingTimeInterval(chat.reply.isEmpty ? Self.noticeFor : Self.lingersFor)
        }

        mutating func notice(_ text: String, now: Date) {
            open(typing: false)
            shown?.notice = text
            shown?.replying = false
            foldAt = now.addingTimeInterval(Self.noticeFor)
        }

        mutating func compose(_ on: Bool, now: Date) {
            guard shown != nil else { return }
            composing = on
            if !on, let fold = foldAt { foldAt = max(fold, now.addingTimeInterval(Self.typingGrace)) }
        }

        /// Fold when it is time and nobody is using it: `held` is the pointer on the island.
        /// Returns when to look again.
        mutating func advance(held: Bool, now: Date) -> Date? {
            guard let chat = shown, let fold = foldAt, !held, !composing, !chat.listening, !chat.replying else { return nil }
            if now >= fold { close(); return nil }
            return fold
        }
    }
}
