import AppKit
import SwiftUI
import TishkaCore

/// Talking to Tishka: what was heard, what he says, and a row to type or speak the next thing.
struct ChatView: View {
    var chat: ChatSnapshot
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let heard = chat.heard, !heard.isEmpty {
                Text(verbatim: heard)
                    .font(.island(12)).foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .padding(.bottom, 4)
            }
            said
            HStack(spacing: 8) {
                if chat.typing {
                    ChatField(replying: chat.replying, ctx: ctx)
                } else {
                    Text(verbatim: chat.listening ? tr("Listening…", "Слушаю…") : "")
                        .font(.island(13)).foregroundStyle(ink.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                TalkButton(listening: chat.listening, ctx: ctx)
                Button { ctx.send(.closeChat) } label: { Image(systemName: "chevron.up") }
                    .buttonStyle(IconButtonStyle())
                    .help(tr("Close the chat", "Свернуть чат"))
                    .accessibilityLabel(tr("Close the chat", "Свернуть чат"))
            }
            .padding(.top, hasWords ? 10 : 0)
        }
        .padding(.horizontal, Dim.pad)
        .accessibilityElement(children: .contain)
    }

    private var hasWords: Bool {
        chat.heard?.isEmpty == false || chat.notice?.isEmpty == false || !chat.reply.isEmpty || chat.replying
    }

    @ViewBuilder private var said: some View {
        if let notice = chat.notice, !notice.isEmpty {
            Text(verbatim: notice)
                .font(.island(14)).foregroundStyle(ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else if !chat.reply.isEmpty {
            ReplyText(text: chat.reply, live: ctx.live)
        } else if chat.replying {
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

/// The text field. It exists only while the chat is open for typing; the panel is key for exactly that long.
struct ChatField: View {
    /// He is still answering, and takes one message at a time.
    var replying: Bool
    var ctx: IslandContext
    @Held private var text = ""
    @FocusState private var focused: Bool
    @Environment(\.ink) private var ink

    nonisolated static let limit = 4000

    var body: some View {
        let prompt = tr("Ask Tishka…", "Спросите Тишку…")
        Group {
            if ctx.live {
                TextField("", text: $text, prompt: Text(verbatim: prompt).foregroundStyle(ink.tertiary))
                    .textFieldStyle(.plain)
                    .foregroundStyle(ink.primary)
                    .focused($focused)
                    .onSubmit(send)
                    .onExitCommand { ctx.send(.closeChat) }
                    .onChange(of: text) { old, new in
                        if old.isEmpty != new.isEmpty { ctx.send(.typing(!new.isEmpty)) }
                    }
                    // Gone with words in it, for good or with the hidden island: nobody is typing, and the chat may fold.
                    // Back with them: it may not.
                    .onAppear { focused = true; if !text.isEmpty { ctx.send(.typing(true)) } }
                    .onDisappear { if !text.isEmpty { ctx.send(.typing(false)) } }
                    .accessibilityLabel(tr("Message to Tishka", "Сообщение Тишке"))
            } else {
                Text(verbatim: prompt).foregroundStyle(ink.tertiary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .font(.island(13))
        .padding(.horizontal, 12)
        .frame(height: Dim.control)
        .background(Capsule().fill(ink.fill))
    }

    private func send() {
        guard !replying else { return }   // the words stay in the field until he can take them
        let message = Self.message(text)
        text = ""
        if let message { ctx.send(.sendChat(message)) }
    }

    /// What is sent for what was typed: trimmed, capped by character; nil for nothing but blanks.
    nonisolated static func message(_ typed: String) -> String? {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : String(trimmed.prefix(limit))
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
