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

    /// - Parameter current: the shape as it is on screen. As long as the tiles show it gets no narrower: the line can end, or
    ///   give way to a card, while the pointer rests on its far end, and the island would fold under a pointer that never moved.
    static func place(_ snapshot: IslandSnapshot, ctx: IslandContext, current: CGRect = .null) -> IslandPlacement {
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
        let header = m.layout != .capsule || !faceInCard || hasTrailing
        let bar = snapshot.revealed ? closed.union(current) : closed
        // The mirror alone needs no more than its picture.
        let rect = m.open(from: bar, content: snapshot.isOpen ? m.openWidth : IslandMetrics.compactWidth, header: header) { width in
            size(SectionsView(snapshot: snapshot, ctx: quiet, header: header).frame(width: width, alignment: .leading),
                 in: CGSize(width: width, height: 10_000)).height.rounded(.up)
        }
        return IslandPlacement(rect: rect, open: true, header: header, faceInCard: faceInCard, trailing: hasTrailing)
    }

    /// macOS' own island shows that the microphone is on, or the screen looked at. When that is his doing, he knows it first.
    static func widensSystemsIsland(_ snapshot: IslandSnapshot) -> Bool { snapshot.mic || snapshot.mood == .listening || snapshot.work != nil }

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
