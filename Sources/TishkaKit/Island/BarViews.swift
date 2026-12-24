import SwiftUI
import TishkaCore

/// What the island's views need besides the snapshot. A value, so a view tree can be built for
/// the live panel, for measuring and for offscreen rendering alike.
struct IslandContext {
    var metrics: IslandMetrics
    /// The live island, for the two values that change too often to be in the snapshot. nil offscreen.
    var island: Island?
    var send: @MainActor (IslandAction) -> Void = { _ in }
    var draft = ChatDraft()
    /// Off while measuring and offscreen: stand-ins replace the text field, the scroll view and the camera.
    var live = false
    /// Offscreen: the moment to draw. nil runs on the clock.
    var now: Date?
    /// Offscreen: the microphone's loudness to draw.
    var level = 0.0
    var hints = IslandHints()
    /// His look and motion, and which key dictates.
    var settings = TishkaCore.Settings()   // not SwiftUI's scene of that name
    /// The panel is on screen and not covered: the mascot may move.
    var visible = true
    /// The language the strings were read in: a change redraws everything.
    var language = L10n.language

    /// How loud the microphone hears the user, 0 to 1. Not followed while nobody sees it: every new value is a frame to draw.
    @MainActor var loudness: Double { visible ? min(1, max(0, island?.level ?? level)) : 0 }
}

/// What is typed in the chat's field so far. It outlives the field, which goes with the chat and with a change of language,
/// and comes back to its words. Only the field writes here.
final class ChatDraft { var text = "" }

/// Which ways to talk the hint row may advertise. The wiring narrows this to what the Mac allows
/// (microphone, key monitoring); dictation also needs `Settings.dictation`.
public struct IslandHints: Equatable, Sendable {
    public var handsFree: Bool
    public var dictation: Bool
    public init(handsFree: Bool = true, dictation: Bool = true) { self.handsFree = handsFree; self.dictation = dictation }
}

/// The bar beside the face: the status line or, with nothing to say, the session dots; then the microphone's dot.
struct TrailingView: View {
    var snapshot: IslandSnapshot
    var ctx: IslandContext
    /// The room there is; the line's text gives way first.
    var maxWidth: CGFloat

    static func isEmpty(_ snapshot: IslandSnapshot) -> Bool {
        snapshot.line == nil && snapshot.dots.isEmpty && !snapshot.mic
    }

    var body: some View {
        HStack(spacing: 8) {
            if let line = snapshot.line {
                StatusLineView(line: line).transition(.content())
            } else if !snapshot.dots.isEmpty {
                DotsView(dots: snapshot.dots).transition(.content())
            }
            if snapshot.mic {
                MicDot(ctx: ctx).transition(.content())
            }
        }
        .frame(maxWidth: maxWidth, alignment: .leading)
        .fixedSize()
    }
}

struct StatusLineView: View {
    var line: StatusLine
    @Environment(\.ink) private var ink

    var body: some View {
        let tint = ink.color(line.tint)
        // A line that asks for something is coloured through; the rest keep colour to the glyph.
        let loud = line.tint == .attention || line.tint == .failed
        HStack(spacing: 5) {
            Group {
                if let symbol = line.icon.symbol {
                    Image(systemName: symbol).font(.system(size: 10.5, weight: .bold)).imageScale(.medium)
                } else {
                    Circle().frame(width: 5, height: 5)
                }
            }
            .foregroundStyle(tint)
            .frame(width: 14, height: 14)
            // ponytail: a line too long for the bar is cut with an ellipsis and read in full in the
            // tooltip; scroll it (a marquee) if cut song titles turn out to bother anyone.
            Text(verbatim: line.text)
                .font(.island(12, .semibold))
                .foregroundStyle(loud ? tint : line.kind == .asleep ? ink.secondary : ink.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            if let meta = line.meta, !meta.isEmpty {
                Text(verbatim: meta)
                    .font(.island(11, .medium)).monospacedDigit()
                    .foregroundStyle(ink.secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.leading, 1)
            }
        }
        .id(line.kind == .dictating ? "dictating" : line.text)   // a different line cross-fades; a ticking one does not
        .help(Text(verbatim: [line.text, line.meta].compactMap { $0 }.joined(separator: "  ")))
        .accessibilityElement(children: .combine)
    }
}

/// One mark per coding session. Hollow: still working. Solid: it has something for you, coloured by what.
struct DotsView: View {
    var dots: [SessionDot]
    @Environment(\.ink) private var ink

    var body: some View {
        HStack(spacing: 5) {
            ForEach(dots) { dot in
                Group {
                    switch dot.state {
                    case .working: Circle().strokeBorder(Ink.project(hue: dot.hue).color, lineWidth: 1.5)
                    case .waiting: Circle().fill(ink.color(.attention))
                    case .failed: Circle().fill(ink.color(.failed))
                    case .done: Circle().fill(ink.color(.done))
                    }
                }
                .frame(width: Dim.dot, height: Dim.dot)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: Self.summary(dots)))
    }

    /// "Sessions: waiting 1, working 2": the dots in words, in a form that is right for any count.
    static func summary(_ dots: [SessionDot]) -> String {
        func count(_ state: SessionDot.State) -> Int { dots.filter { $0.state == state }.count }
        let parts: [(String, Int)] = [
            (tr("waiting", "в ожидании"), count(.waiting)), (tr("stopped", "с ошибкой"), count(.failed)),
            (tr("done", "готово"), count(.done)), (tr("working", "в работе"), count(.working)),
        ]
        return tr("Sessions: ", "Сессии: ") + parts.filter { $0.1 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
    }
}

/// The orange dot: the microphone is open (hands-free or dictation). It swells with the voice; a click stops hands-free.
struct MicDot: View {
    var ctx: IslandContext
    @Environment(\.ink) private var ink

    var body: some View {
        let level = ctx.loudness
        let orange = ink.color(.listening)
        Button { ctx.send(.stopHandsFree) } label: {
            Circle().fill(orange)
                .frame(width: Dim.micDot, height: Dim.micDot)
                .scaleEffect(1 + level * 0.5)
                .background(Circle().fill(orange.opacity(0.28)).padding(-(1 + level * 5)))
                .animation(.linear(duration: 0.08), value: level)
                .frame(width: 2 * Dim.micDot, height: 2 * Dim.micDot)   // the halo's room, and a target worth clicking
                .contentShape(Rectangle())
        }
        .buttonStyle(BareButtonStyle())
        .help(tr("Listening. Click to stop hands-free", "Слушает. Нажмите, чтобы выключить режим без рук"))
        .accessibilityLabel(tr("Microphone is on", "Микрофон включён"))
        .accessibilityHint(tr("Stops hands-free listening", "Выключает режим без рук"))
    }
}
