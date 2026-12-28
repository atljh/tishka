import AppKit
import SwiftUI
import TishkaCore

/// Talking to Tishka: what was heard, what he says, and a row to type or speak the next thing.
struct ChatView: View {
    var chat: ChatSnapshot
    /// His hands are at work for it: what is typed or said now is for them.
    var working = false
    var handsFree = false
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let heard = chat.heard, !heard.isEmpty {
                Text(verbatim: heard)
                    .font(.island(12)).foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .padding(.bottom, 4)
                    .transition(.content())
            }
            said.transition(.content())
            HStack(spacing: 8) {
                if chat.typing {
                    ChatField(prompt: ChatInvite.prompt(working: working, handsFree: handsFree), chat: chat, ctx: ctx)
                } else if !chat.listening {
                    ChatInvite(working: working, ctx: ctx)
                } else {
                    Text(verbatim: tr("Listening…", "Слушаю…"))
                        .font(.island(13)).foregroundStyle(ink.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if chat.replying, !chat.listening, !working {   // at work he has a Stop of his own
                    Button { ctx.send(.stopReply) } label: { Image(systemName: "stop.fill") }
                        .buttonStyle(IconButtonStyle())
                        .help(tr("Stop answering", "Остановить ответ"))
                        .accessibilityLabel(tr("Stop answering", "Остановить ответ"))
                } else {
                    TalkButton(listening: chat.listening, ctx: ctx)
                }
                Button { ctx.send(.closeChat) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(IconButtonStyle())
                    .help(tr("Close the chat", "Свернуть чат"))
                    .accessibilityLabel(tr("Close the chat", "Свернуть чат"))
            }
            .padding(.top, hasWords ? 10 : 0)
            .geometryGroup()   // Stop and the microphone take turns in one place, on the move too
        }
        .padding(.horizontal, Dim.pad)
        .accessibilityElement(children: .contain)
    }

    private var hasWords: Bool {
        chat.heard?.isEmpty == false || chat.notice?.isEmpty == false || !chat.reply.isEmpty || chat.replying && !working
    }

    @ViewBuilder private var said: some View {
        if let notice = chat.notice, !notice.isEmpty {
            Text(verbatim: notice)
                .font(.island(14)).foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if !chat.reply.isEmpty {
            ReplyText(text: chat.reply, live: ctx.live)
        } else if chat.replying, !working {   // what he is at stands right above
            Text(verbatim: tr("Thinking…", "Думаю…")).font(.island(14)).foregroundStyle(ink.tertiary)
        }
    }
}

/// The reply: as tall as its text up to six lines, then it scrolls, held at the newest line.
struct ReplyText: View {
    var text: String
    var live: Bool
    @Environment(\.ink) private var ink

    private static let font = NSFont.systemFont(ofSize: 14)
    private static let spacing: CGFloat = 2
    static let maxHeight: CGFloat = {
        let line = (font.ascender - font.descender + font.leading).rounded(.up)
        return 6 * line + 5 * spacing
    }()

    var body: some View {
        let words = Text(verbatim: text)
            .font(.island(14)).foregroundStyle(ink.primary)
            .lineSpacing(Self.spacing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        ViewThatFits(in: .vertical) {
            words
            Group {
                if live {
                    // No scroller: an always-visible one takes a strip of the card and cuts the lines short.
                    ScrollView { words }.defaultScrollAnchor(.bottom).scrollIndicators(.never)
                } else {
                    // A scroll view draws nothing offscreen: the same box, cut to its last lines.
                    Color.clear.overlay(alignment: .bottom) { words }.clipped()
                }
            }
            .frame(height: Self.maxHeight)
            // ponytail: the fade says "more above" and stays when scrolled to the very top; follow the
            // scroll offset (onScrollGeometryChange, macOS 15) if the dimmed first line bothers anyone.
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.13)],
                                 startPoint: .top, endPoint: .bottom))
        }
        .frame(maxHeight: Self.maxHeight)
        .fixedSize(horizontal: false, vertical: true)   // as tall as the words, not as tall as allowed
    }
}

/// What looks like the text field before there is one: the island takes the keyboard only for whoever means to write.
struct ChatInvite: View {
    var working = false
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    static func prompt(working: Bool, handsFree: Bool = false) -> String {
        handsFree ? tr("Speak, or write…", "Говорите или пишите…") : working ? tr("Correct me as I go…", "Поправьте на ходу…") : tr("Ask Tishka…", "Спросите Тишку…")
    }

    var body: some View {
        Button { ctx.send(.tapBar) } label: {
            HStack(spacing: 3) {
                Text(verbatim: Self.prompt(working: working))
                    .font(.island(13)).foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                ForEach(ctx.hints.chat.caps, id: \.self) { KeyCap($0) }
            }
            .padding(.leading, 12).padding(.trailing, 8)
            .frame(height: Dim.control)
            .background(Capsule().fill(ink.fill))
            .contentShape(Capsule())
        }
        .buttonStyle(BareButtonStyle())
        .accessibilityLabel(tr("Message to Tishka", "Сообщение Тишке"))
    }
}

/// The text field. It exists only while the chat is open for typing; the panel is key for exactly that long.
struct ChatField: View {
    var prompt: String
    var chat: ChatSnapshot
    var ctx: IslandContext
    /// Return was pressed while he was still answering: the words go as soon as he is done.
    @Held private var waits = false
    @Environment(\.ink) private var ink

    var body: some View {
        Group {
            if ctx.live {
                TypingField(draft: ctx.draft, prompt: prompt, waits: waits, ink: ink, onEdit: edit, onReturn: send) { ctx.send(.escape) }
            } else {
                Text(verbatim: prompt).foregroundStyle(ink.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.island(13))
        .padding(.horizontal, 12)
        .frame(height: Dim.control)
        .background(Capsule().fill(ink.fill))
        .onChange(of: chat.replying) {
            guard waits, !chat.replying else { return }
            waits = false
            if !chat.stopped { send() }   // whoever stops him has the last word: nothing begins by itself after that
        }
    }

    private func edit(_ text: String) {
        let before = ctx.draft.text
        guard text != before else { return }
        ctx.draft.text = text
        waits = false
        // The first key, and the field emptied. While he listens any key: the user would rather type.
        if text.isEmpty != before.isEmpty || ctx.island?.snapshot.chat?.listening == true { ctx.send(.typing(!text.isEmpty)) }
    }

    /// He takes one message at a time. One he takes he begins to answer at once; one he does not stays in the field.
    /// While he answers only "stop" is meant for him, and whatever is for his hands when they are at work: the rest waits,
    /// unless it is written on.
    private func send() {
        guard let island = ctx.island else { return }
        if island.snapshot.chat?.replying == true {
            let stop = Brain.isStop(ctx.draft.text)
            guard stop || island.snapshot.takesWords else {
                waits = !ctx.draft.text.allSatisfy(\.isWhitespace)
                return
            }
            ctx.send(stop ? .stopReply : .sendChat(ctx.draft.text))
            ctx.draft.text = ""
        } else {
            ctx.send(.sendChat(ctx.draft.text))   // the island trims it, cuts it to size and passes over blanks
            if island.snapshot.chat?.replying == true || ctx.draft.text.allSatisfy(\.isWhitespace) { ctx.draft.text = "" }
        }
        // To the island a message sent is the end of the typing: it would fold the chat over words that are still there.
        ctx.send(.typing(!ctx.draft.text.isEmpty))
    }
}

/// One line to type in: AppKit's own field. SwiftUI's has all of its words selected after every Return and whenever it
/// gets the keyboard back, and the next key would replace them.
private struct TypingField: NSViewRepresentable {
    var draft: ChatDraft
    var prompt: String
    var waits: Bool
    var ink: Ink
    var onEdit: (String) -> Void
    var onReturn: () -> Void
    var onCancel: () -> Void

    func makeNSView(context: Context) -> Field {
        let field = Field()
        field.stringValue = draft.text
        field.delegate = field
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.alignment = .natural
        field.font = .systemFont(ofSize: 13)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        field.owner = self
        if field.stringValue != draft.text { field.stringValue = draft.text }   // sent by itself
        field.textColor = NSColor(waits ? ink.secondary : ink.primary)
        // For another prompt AppKit begins the editing of an empty field anew, and takes the editor's frame for the field's. That is
        // still as wide as the words just sent: the next long ones would run on over the buttons.
        if field.stringValue.isEmpty { field.currentEditor()?.frame = field.bounds }
        field.placeholderAttributedString = NSAttributedString(string: prompt, attributes: [.foregroundColor: NSColor(ink.tertiary), .font: NSFont.systemFont(ofSize: 13)])
        field.setAccessibilityLabel(tr("Message to Tishka", "Сообщение Тишке"))
    }

    final class Field: NSTextField, NSTextFieldDelegate {
        var owner: TypingField?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.initialFirstResponder = self
            window?.makeFirstResponder(self)
        }

        /// Whenever the keyboard comes to a field, with Tab too, AppKit selects all there is: one writes on at the end instead.
        override func selectText(_ sender: Any?) {
            super.selectText(sender)
            currentEditor()?.selectedRange = NSRange(location: stringValue.utf16.count, length: 0)
        }

        func controlTextDidChange(_ notification: Notification) { owner?.onEdit(stringValue) }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            switch command {
            case #selector(insertNewline(_:)):
                owner?.onReturn()
                if let left = owner?.draft.text, left != stringValue { stringValue = left }
            case #selector(cancelOperation(_:)):
                owner?.onCancel()
            default:
                return false
            }
            return true
        }
    }
}

/// The microphone: ask one question by voice. While it records it is red, swells with the voice, and a click sends.
struct TalkButton: View {
    var listening: Bool
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    var body: some View {
        let level = listening ? ctx.loudness : 0
        let red = ink.color(.failed)
        Button { ctx.send(.talk) } label: { Image(systemName: "mic.fill") }
            .buttonStyle(IconButtonStyle(fill: listening ? red : nil))
            .background(Circle().fill(red.opacity(listening ? 0.3 : 0)).padding(-(2 + level * 5)))
            .animation(.linear(duration: 0.08), value: level)
            .help(listening ? tr("Send now", "Отправить сейчас") : tr("Ask by voice", "Спросить голосом"))
            .accessibilityLabel(listening ? tr("Send now", "Отправить сейчас") : tr("Ask by voice", "Спросить голосом"))
    }
}
