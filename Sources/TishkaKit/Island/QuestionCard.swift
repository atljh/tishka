import SwiftUI
import TishkaCore

/// A session waits for the user: who asks, what, and the one thing to do about it.
/// The face's place on the left is left empty here; `IslandView` moves the one mascot into it.
struct QuestionCard: View {
    var question: Question
    /// All waiting sessions, this one included.
    var waitingCount: Int
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    static let faceGap: CGFloat = 12

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Self.faceGap) {
                Color.clear.frame(width: ctx.metrics.cardFace.width, height: ctx.metrics.cardFace.height)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: question.title)
                            .font(.island(12, .semibold)).foregroundStyle(ink.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        if waitingCount > 1 {
                            Text(verbatim: tr("+\(waitingCount - 1) more", "и ещё \(waitingCount - 1)"))
                                .font(.island(11, .medium)).foregroundStyle(ink.tertiary).lineLimit(1).fixedSize()
                        }
                    }
                    text.padding(.top, 2)
                    details
                }
                // A line or two with no buttons sits beside the middle of his face, not above it.
                .frame(minHeight: Dim.cardFace)
            }
            if case .confirm(let asked, let deadline, false) = question.kind {
                // Under the whole card: the time runs out for all of it, not for the buttons.
                CountdownBar(asked: asked, deadline: deadline, now: ctx.now).id(deadline).padding(.top, 12)
            }
        }
        .padding(.horizontal, Dim.pad)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(verbatim: question.session == SessionID.hands
            ? tr("Tishka asks", "Тишка спрашивает") : tr("Question from \(question.title)", "Вопрос от \(question.title)")))
    }

    private var opens: Bool {
        switch question.kind {
        case .open, .setup: return true
        case .confirm, .notice: return false
        }
    }

    @ViewBuilder private var text: some View {
        let asking: Bool = { if case .confirm = question.kind { return true } else { return false } }()
        // In one paragraph: a few line breaks would push the buttons off the display.
        let said = question.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let body = Group {
            if asking {
                // What is about to be allowed is shown to its last word, with the buttons under it. In the letters of any
                // alphabet as much as the core hands on fits the smallest display; in wider signs (⸻, ﷽) it is written smaller.
                // ponytail: six points are the end of it. Words of the widest cuneiform signs (𒐫) would still push the buttons off.
                ViewThatFits(in: .vertical) { ForEach([15, 10, 6], id: \.self) { words(said, size: $0) } }
            } else {
                words(said, size: 15).lineLimit(3)
            }
        }
        .help(Text(verbatim: said))
        if opens {
            Button { ctx.send(.openQuestion) } label: { body.contentShape(Rectangle()) }
                .buttonStyle(BareButtonStyle())
        } else {
            body
        }
    }

    private func words(_ text: String, size: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.island(size, .semibold)).foregroundStyle(ink.primary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var details: some View {
        switch question.kind {
        case .open:
            actions { Button(tr("Open", "Открыть")) { ctx.send(.openQuestion) }.buttonStyle(PillButtonStyle(primary: true)) }
        case .confirm(_, _, let answered):
            if !answered {
                actions {
                    Button { ctx.send(.answer(false)) } label: {
                        HStack(spacing: 6) { Text(verbatim: tr("Cancel", "Отмена")); KeyCap("⌘⎋") }
                    }
                    .buttonStyle(PillButtonStyle())
                    .accessibilityLabel(tr("Cancel", "Отмена"))
                    Button { ctx.send(.answer(true)) } label: {
                        HStack(spacing: 6) { Text(verbatim: tr("Allow", "Разрешить")); KeyCap("⌘↩", onColor: true) }
                    }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .accessibilityLabel(tr("Allow", "Разрешить"))
                }
            }
        case .setup(let state):
            VStack(alignment: .leading, spacing: 6) {
                check(state.accessibility, tr("Use your Mac: mouse and keyboard", "Управление Mac: мышь и клавиатура"))
                if !state.accessibility, let button = state.wholeMac {
                    Text(verbatim: tr("In System Settings press +, choose Tishka, then “\(button)”.", "В настройках нажмите +, выберите Tishka, затем «\(button)»."))
                        .font(.island(12)).foregroundStyle(ink.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 24)   // under the words of the line above
                }
                check(state.screen, tr("Screen Recording: seeing the screen", "Запись экрана: видеть экран"))
            }
            .padding(.top, 10)
            actions { Button(tr("Open Settings", "Открыть настройки")) { ctx.send(.openQuestion) }.buttonStyle(PillButtonStyle(primary: true)) }
        case .notice:
            EmptyView()
        }
    }

    private func actions<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            buttons()
        }
        .padding(.top, 12)
    }

    private func check(_ allowed: Bool, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: allowed ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(ink.color(allowed ? .done : .listening))
                .frame(width: 16)
            Text(verbatim: label).font(.island(12.5)).foregroundStyle(allowed ? ink.secondary : ink.primary)
                .fixedSize(horizontal: false, vertical: true)   // beside a pair of eyes the longer one takes two lines
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: label))
        .accessibilityValue(allowed ? tr("allowed", "разрешено") : tr("not allowed yet", "ещё не разрешено"))
    }
}

/// How long is left to answer: full when the question was asked, empty at the deadline.
struct CountdownBar: View {
    var asked: Date
    var deadline: Date
    /// A fixed moment (offscreen); nil runs on the clock.
    var now: Date?
    @Held private var began = Date()
    @Environment(\.ink) private var ink

    /// Entries a quarter of a second apart or closer would keep SwiftUI's frame clock running between them (measured on macOS 27).
    static let step: TimeInterval = 0.5

    var body: some View {
        if let now {
            bar(Self.fraction(left: deadline.timeIntervalSince(now), of: deadline.timeIntervalSince(asked)))
        } else {
            let span = deadline.timeIntervalSince(asked)
            // Ends with the deadline: nothing keeps ticking under an expired card.
            let ticks = stride(from: 0, through: max(0, deadline.timeIntervalSince(began)), by: Self.step).lazy.map { began.addingTimeInterval($0) }
            TimelineView(.explicit(ticks)) { bar(Self.fraction(left: deadline.timeIntervalSince($0.date), of: span)) }
        }
    }

    nonisolated static func fraction(left: TimeInterval, of span: TimeInterval) -> Double {
        span > 0 ? min(1, max(0, left / span)) : 0
    }

    private func bar(_ fraction: Double) -> some View {
        Capsule().fill(ink.fill)
            .frame(height: 2)
            .overlay(alignment: .leading) {
                GeometryReader { geo in Capsule().fill(ink.color(.attention)).frame(width: geo.size.width * fraction) }
            }
            .accessibilityElement()
            .accessibilityLabel(tr("Time left to answer", "Осталось времени на ответ"))
            .accessibilityValue(Text(verbatim: tr("\(Int(fraction * 100))%", "\(Int(fraction * 100)) %")))
    }
}
