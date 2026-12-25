import SwiftUI
import TishkaCore

/// Tishka's hands at work: what he is doing now, a way to stop him, how far along he is.
struct WorkView: View {
    var work: WorkStatus
    var ctx: IslandContext
    @Environment(\.ink) private var ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Text(verbatim: work.doing)
                    .font(.island(15, .semibold)).foregroundStyle(ink.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: Dim.control, alignment: .leading)
                Button(tr("Stop", "Стоп")) { ctx.send(.stopWork) }.buttonStyle(PillButtonStyle())
            }
            Text(verbatim: work.step > 0 ? tr("Step \(work.step)", "Шаг \(work.step)") + " · " + work.task : work.task)
                .font(.island(11)).foregroundStyle(ink.secondary)
                .lineLimit(1)
                .padding(.top, 2)
            ProgressLine(step: work.step, still: ctx.now != nil, reduceMotion: ctx.settings.reducesMotion(system: reduceMotion))
                .padding(.top, 10)
        }
        // The second line of a longer title is there at once, so the lines under it make room at once: they would slide through it.
        .transaction { $0.animation = nil }
        .geometryGroup()
        .padding(.horizontal, Dim.pad)
        .accessibilityElement(children: .contain)
    }
}

/// A quiet line that a brighter stretch crosses once for every step taken. Between steps nothing moves.
struct ProgressLine: View {
    var step: Int
    /// Offscreen: the stretch stands part of the way across.
    var still = false
    var reduceMotion = false
    @Held private var appeared = false
    @Environment(\.ink) private var ink

    private static let stretch = 0.3

    private struct Pass: Equatable {
        var step: Int
        var appeared: Bool
    }

    var body: some View {
        let accent = ink.color(.accent)
        Capsule().fill(accent.opacity(0.3))
            .frame(height: 2)
            .overlay {
                GeometryReader { geo in
                    let width = geo.size.width, share = Self.stretch
                    Capsule().fill(accent)
                        .frame(width: width * share)
                        .keyframeAnimator(initialValue: still ? 0.42 : 1.0, trigger: Pass(step: reduceMotion ? 0 : step, appeared: appeared)) { stretch, at in
                            stretch.offset(x: width * (at * (1 + share) - share))
                        } keyframes: { _ in
                            MoveKeyframe(0.0)
                            CubicKeyframe(1.0, duration: 0.9)
                        }
                }
                .clipShape(Capsule())
            }
            .onAppear { if !still, !reduceMotion { appeared = true } }
            .accessibilityHidden(true)
    }
}
