import AppKit
import SwiftUI
import TishkaCore

/// Works out where the shape goes for a snapshot, before anything is drawn.
///
/// The two sizes that depend on text (how wide the bar's line is, how tall the open part is) are
/// asked of SwiftUI itself with a hosting controller that is never on screen, so they are exactly
/// what the views will take. The rest is `IslandMetrics`.
@MainActor
enum IslandLayout {
    private static let sizer = NSHostingController(rootView: AnyView(EmptyView()))

    static func place(_ snapshot: IslandSnapshot, ctx: IslandContext) -> IslandPlacement {
        let m = ctx.metrics
        var quiet = ctx   // stand-ins only: measuring must not open the camera or take the keyboard
        quiet.live = false
        quiet.island = nil
        quiet.send = { _ in }

        let hasTrailing = !TrailingView.isEmpty(snapshot)
        let trailing = hasTrailing ? size(TrailingView(snapshot: snapshot, ctx: quiet, maxWidth: m.maxTrailing), in: CGSize(width: 10_000, height: m.bar)).width.rounded(.up) : 0
        let closed = m.closed(trailing: trailing)
        guard snapshot.isOpen || snapshot.mirror else {
            return IslandPlacement(rect: closed, trailing: hasTrailing)
        }

        let faceInCard = snapshot.question != nil
        let header = m.layout == .notch || !faceInCard || hasTrailing
        // The mirror alone needs no more than its picture; the bar keeps the width it had.
        let content = snapshot.isOpen ? m.openWidth : max(IslandMetrics.compactWidth, closed.width - 2 * m.flare)
        let sections = size(SectionsView(snapshot: snapshot, ctx: quiet, header: header).frame(width: content, alignment: .leading),
                            in: CGSize(width: content, height: 10_000)).height.rounded(.up)
        return IslandPlacement(rect: m.open(content: content, sections: sections, header: header), open: true, header: header,
                               faceInCard: faceInCard, content: content, trailing: hasTrailing)
    }

    private static func size<Content: View>(_ view: Content, in proposal: CGSize) -> CGSize {
        sizer.rootView = AnyView(view.environment(\.colorScheme, .dark))
        return sizer.sizeThatFits(in: proposal)
    }
}

/// What the live panel draws: the island's snapshot and where the controller has put the shape.
/// The controller assigns both in one animated transaction.
@MainActor @Observable
final class IslandModel {
    var snapshot: IslandSnapshot
    var place: IslandPlacement
    var ctx: IslandContext

    init(snapshot: IslandSnapshot, ctx: IslandContext) {
        self.snapshot = snapshot
        self.ctx = ctx
        place = IslandLayout.place(snapshot, ctx: ctx)
    }
}

/// The panel's content: the island on its stage, dark whatever the system says.
struct IslandStage: View {
    let model: IslandModel
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        IslandView(snapshot: model.snapshot, place: model.place, ctx: model.ctx, canvas: model.ctx.metrics.stage)
            .id(model.ctx.language)
            .environment(\.ink, Ink(strong: contrast == .increased))
            .environment(\.colorScheme, .dark)
            .padding(.top, IslandMetrics.overhang)   // the stage has a row above the display too
            .ignoresSafeArea()   // the stage starts at the display's very top, housing or not
    }
}
