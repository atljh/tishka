import SwiftUI
import TishkaCore

/// Where the shape is and what is in it, for one snapshot on one display. Computed by
/// `IslandLayout` before anything moves, so the panel can make room first.
struct IslandPlacement: Equatable {
    /// The shape, in stage coordinates (x from the display's centre line, y down from its top).
    var rect: CGRect
    /// Grown: something hangs under the bar.
    var open = false
    /// The bar row shows. Always round a camera; a capsule drops it when the face has moved into a card.
    var header = true
    var faceInCard = false
    /// The status line or the microphone's dot shows.
    var trailing = false
}

/// Everything under the bar, in order, each part only when its data is there.
struct SectionsView: View {
    var snapshot: IslandSnapshot
    var ctx: IslandContext
    /// A bar row sits above: it already gives the air a card would otherwise need on top.
    var header: Bool
    var hoveredTile: String?

    static func topPad(header: Bool) -> CGFloat { header ? 6 : Dim.pad }

    var body: some View {
        let asking = snapshot.question != nil
        let working = snapshot.work != nil && !asking
        let dictating = snapshot.dictation != nil
        let bar = header ? ctx.metrics.header(open: true) : 0, top = Self.topPad(header: header)
        // A section moves as one, so that a line that joins it on the way (`geometryGroup`) is in its place from the start.
        VStack(alignment: .leading, spacing: 0) {
            if let question = snapshot.question {
                QuestionCard(question: question, waitingCount: snapshot.waitingCount, ctx: ctx)
                    // Its buttons stay on the display: past this height what is asked gives way.
                    .frame(maxHeight: ctx.metrics.tallest - bar - top - Dim.pad, alignment: .top)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, Dim.pad)
                    // Another question is another card, or its buttons would slide through the longer text. It is seen to be new, too.
                    .id(question.session + question.text)
                    .transition(.content())
            } else if let work = snapshot.work {
                WorkView(work: work, ctx: ctx)
                    .padding(.top, header ? 4 : 0).padding(.bottom, Dim.pad)
                    .transition(.content())
            }
            if let dictation = snapshot.dictation {
                if asking || working { SectionRule().padding(.bottom, 12) }
                DictationView(dictation: dictation, ctx: ctx)
                    .padding(.top, !(asking || working) && header ? 4 : 0).padding(.bottom, Dim.pad)
                    .geometryGroup()
                    .transition(.content())
            }
            if let chat = snapshot.chat {
                if asking || working || dictating { SectionRule().padding(.bottom, 12) }
                ChatView(chat: chat, working: snapshot.work != nil, handsFree: snapshot.handsFree, ctx: ctx)
                    .padding(.top, !(asking || working || dictating) && header ? 4 : 0).padding(.bottom, Dim.pad)
                    .geometryGroup()
                    .transition(.content())
            } else if snapshot.revealed {
                // Where the chat's own field comes: a click turns the one into the other, and nothing moves under the pointer.
                if asking || working || dictating { SectionRule().padding(.bottom, 12) }
                HStack(spacing: 8) {
                    ChatInvite(working: snapshot.work != nil, ctx: ctx)
                    TalkButton(listening: false, ctx: ctx)
                }
                .padding(.horizontal, Dim.pad)
                .padding(.top, !(asking || working || dictating) && header ? 4 : 0).padding(.bottom, Dim.pad)
                .contentShape(Rectangle())
                .onTapGesture { ctx.send(.tapBar) }   // beside the field is as good as in it
                .geometryGroup()
                .transition(.content())
            }
            if snapshot.revealed {
                Group {
                    SectionRule().padding(.bottom, 6)
                    TilesView(summary: snapshot.summary, tiles: snapshot.tiles, ctx: ctx, hovered: hoveredTile)
                        .geometryGroup()
                    if ctx.hints.handsFree || ctx.hints.dictation && ctx.settings.dictation {
                        HintRow(handsFree: snapshot.handsFree, ctx: ctx)
                            .padding(.top, 2).padding(.bottom, 6)
                            .transition(.content(snapshot.tiles.count))
                    } else { Color.clear.frame(height: 6) }
                }
                // A click on any free spot of the list opens the chat as well.
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(TapGesture().onEnded { ctx.send(.tapBar) }, including: snapshot.chat?.typing == true ? .subviews : .all)
            }
            if snapshot.mirror {
                MirrorView(ctx: ctx)
                    .padding(.top, snapshot.isOpen ? 4 : (header ? 4 : 0)).padding(.bottom, Dim.pad)
                    .transition(.content())
            }
        }
        .padding(.top, top)
        .contentTransition(.identity)   // words that change do so at once: faded, both would be read together
    }
}

/// The island's outline at its place on the stage. One animatable value, so the fill, the clip
/// and the yellow line move as one.
struct PlacedShape: Shape {
    var rect: CGRect
    var flare: CGFloat
    var radius: CGFloat

    var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
        get { AnimatablePair(rect.animatableData, radius) }
        set { rect.animatableData = newValue.first; radius = newValue.second }
    }

    func path(in _: CGRect) -> Path { IslandShape(flare: flare, radius: radius).path(in: rect) }
}

/// The island: one black shape and what shows through it.
///
/// Everything is placed in stage coordinates on a canvas that never resizes. The shape's rectangle
/// animates, and with it the sections that stay; one that arrives sits where it will end up and is
/// uncovered as the shape grows over it, so nothing reflows on the way.
struct IslandView: View {
    var snapshot: IslandSnapshot
    var place: IslandPlacement
    var ctx: IslandContext
    /// The stage: as wide as the shape can ever get, the display's top edge at its top.
    var canvas: CGSize
    var hoveredTile: String?
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let m = ctx.metrics, rect = place.rect, head = m.header(open: place.open)
        let outline = PlacedShape(rect: rect.offsetBy(dx: canvas.width / 2, dy: 0), flare: m.flare,
                                  radius: place.open ? Dim.openRadius : m.closedRadius)
        let frame = face(m, head)
        ZStack(alignment: .topLeading) {
            if ctx.live { edgeStrip(rect) }   // for clicks only: a picture of the island has no use for it
            outline.fill(.black)
            ZStack(alignment: .topLeading) {
                // Down to the first row of what hangs under it: no dead strip between the two.
                if place.header { barButton(head + (place.open ? SectionsView.topPad(header: true) : 0), rect) }
                if place.open {
                    SectionsView(snapshot: snapshot, ctx: ctx, header: place.header, hoveredTile: hoveredTile)
                        .frame(width: rect.width - 2 * m.flare, alignment: .leading)
                        .offset(x: x(rect.minX + m.flare), y: rect.minY + (place.header ? head : 0))
                        .transition(.content())
                }
                if place.header, place.trailing {
                    TrailingView(snapshot: snapshot, ctx: ctx, maxWidth: m.maxTrailing)
                        .frame(height: head)
                        .offset(x: x(trailingX(m, rect)), y: rect.minY)
                }
                Button { ctx.send(.tapBar) } label: {
                    FaceView(snapshot: snapshot, ctx: ctx, large: place.faceInCard)
                        .frame(width: frame.width, height: frame.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(BareButtonStyle())
                .offset(x: x(frame.minX), y: frame.minY)
                .accessibilityHidden(place.header)   // with a bar row, the bar button speaks for him
                .spoken(as: snapshot, ctx)
            }
            .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
            .clipShape(outline)
            edge(outline).allowsHitTesting(false)
        }
        .frame(width: canvas.width, height: canvas.height, alignment: .topLeading)
        // Reduce Motion: sizes and places change at once. What arrives still fades in: those
        // transitions carry their own timing.
        .transaction { if ctx.settings.reducesMotion(system: reduceMotion) { $0.animation = nil } }
    }

    /// Stage x (from the centre line) to canvas x.
    private func x(_ stage: CGFloat) -> CGFloat { stage + canvas.width / 2 }

    /// The island's way up to the display's edge. A capsule floats a few points under the edge,
    /// and a pointer thrown at the edge comes to rest in that gap: so the gap is the island's too,
    /// too faint to see but not fully transparent, because fully transparent pixels belong to the
    /// window below. It starts in the overhang and ends one point inside the shape, so that every
    /// row from the edge down has something of the island's in the row above it (see `overhang`).
    private func edgeStrip(_ rect: CGRect) -> some View {
        Color.black.opacity(0.02)
            .frame(width: rect.width, height: IslandMetrics.overhang + rect.minY + 1)
            .onTapGesture { ctx.send(.tapBar) }   // not a button: nothing to see, to focus or to read out
            .offset(x: x(rect.minX), y: -IslandMetrics.overhang)
            .accessibilityHidden(true)
    }

    /// The bar is one button: a click opens the chat.
    private func barButton(_ head: CGFloat, _ rect: CGRect) -> some View {
        Button { ctx.send(.tapBar) } label: { Color.clear.contentShape(Rectangle()) }
            .buttonStyle(BareButtonStyle())
            .frame(width: rect.width, height: head)
            .offset(x: x(rect.minX), y: rect.minY)
            .spoken(as: snapshot, ctx)
    }

    /// What VoiceOver says he is up to: the mood, then the line or, with none, how many sessions there are and how they stand.
    static func spoken(_ snapshot: IslandSnapshot) -> String {
        let mood: String
        switch snapshot.mood {
        case .idle: mood = tr("at rest", "отдыхает")
        case .listening: mood = tr("listening", "слушает")
        case .working: mood = tr("working", "работает")
        case .needsYou: mood = tr("needs you", "ждёт вас")
        case .done: mood = tr("done", "готово")
        case .failed: mood = tr("it did not work", "не получилось")
        case .sleep: mood = tr("asleep", "спит")
        case .dance: mood = tr("dancing", "танцует")
        }
        let line = snapshot.line.map { [$0.text, $0.meta].compactMap { $0 }.joined(separator: " ") }
        return [mood, line ?? snapshot.summary.replacingOccurrences(of: " · ", with: ", ")].filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// The mascot's box, in stage coordinates.
    func face(_ m: IslandMetrics, _ head: CGFloat) -> CGRect {
        let rect = place.rect
        if place.faceInCard {
            let y = rect.minY + (place.header ? head : 0) + SectionsView.topPad(header: place.header)
            return CGRect(origin: CGPoint(x: rect.minX + m.flare + Dim.pad, y: y), size: m.cardFace)
        }
        let x: CGFloat
        switch m.layout {
        case .notch, .island: x = -m.left - (m.ear + m.face.width) / 2
        case .capsule: x = rect.minX + (place.open ? Dim.pad - 2 : place.trailing ? m.lead : (rect.width - m.face.width) / 2)
        }
        return CGRect(origin: CGPoint(x: x, y: rect.minY + (head - m.face.height) / 2), size: m.face)
    }

    func trailingX(_ m: IslandMetrics, _ rect: CGRect) -> CGFloat {
        switch m.layout {
        case .notch, .island: return m.right + m.gap
        case .capsule:
            let inset = place.open ? Dim.pad - 2 : m.lead
            return rect.minX + inset + (place.faceInCard ? 2 : m.face.width + m.gap)
        }
    }

    /// The yellow line of a waiting question, or the plain edge Increase Contrast asks for.
    private func edge(_ outline: PlacedShape) -> some View {
        let asking = snapshot.question != nil
        let color = asking ? ink.color(.attention).opacity(ink.strong ? 1 : 0.6) : Color.white.opacity(ink.strong ? 0.55 : 0)
        // Always in the tree, so it grows with the shape; put in only when a question comes, it would
        // wait at the size the shape is heading for. Stroked on the edge and clipped: the inner half shows.
        return outline.stroke(color, lineWidth: asking ? 3 : 2).clipShape(outline)
    }
}

private extension View {
    /// How the island's main button reads to VoiceOver: his name, what he is up to, what a click does, and a way to the rows
    /// that a pointer brings out.
    func spoken(as snapshot: IslandSnapshot, _ ctx: IslandContext) -> some View {
        accessibilityLabel(Text(verbatim: AppInfo.name))
            .accessibilityValue(Text(verbatim: IslandView.spoken(snapshot)))
            .accessibilityHint(tr("Opens the chat", "Открывает чат"))
            .accessibilityAction(named: tr("Show the list", "Показать список")) { ctx.island?.reveal(for: 60) }
    }
}

/// The one mascot. A view of its own, so that a stir redraws him and nothing else.
private struct FaceView: View {
    var snapshot: IslandSnapshot
    var ctx: IslandContext
    /// In a card, where every frame shows.
    var large: Bool
    @Held private var memory = MascotMemory()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        MascotView(input: MascotInput(trail: memory.trail(of: snapshot, stirredAt: ctx.island?.stirredAt ?? snapshot.moodSince),
                                      look: ctx.settings.look, speaking: snapshot.speaking,
                                      lively: ctx.settings.isLively(system: reduceMotion),
                                      reducedMotion: ctx.settings.reducesMotion(system: reduceMotion)),
                   rate: large ? 60 : 30, at: ctx.now, running: ctx.visible)
    }
}

/// What he was up to before, so that every change starts from what is on screen. A plain object the view keeps:
/// noting the same thing twice changes nothing, so drawing may do it, and nobody is told.
@MainActor final class MascotMemory {
    private var trail: MascotTrail?

    func trail(of snapshot: IslandSnapshot, stirredAt: Date) -> MascotTrail {
        let since = snapshot.moodSince.timeIntervalSinceReferenceDate
        var trail = trail ?? MascotTrail(mood: snapshot.previousMood, at: since)
        trail.note(mood: snapshot.mood, since: since, stirred: stirredAt.timeIntervalSinceReferenceDate)
        self.trail = trail
        return trail
    }
}
