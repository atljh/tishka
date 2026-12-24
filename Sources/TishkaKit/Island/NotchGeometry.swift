import AppKit

/// The few numbers of a display that the island's geometry depends on, so the rules run without a screen.
struct ScreenFacts: Equatable, Sendable {
    /// `frame.size`.
    var size: CGSize
    /// `frame.maxY - visibleFrame.maxY`: 0 while the menu bar hides itself and in a full-screen Space.
    var menuBar: CGFloat
    /// `safeAreaInsets.top`: how far the camera housing reaches down; 0 without one.
    var safeTop: CGFloat = 0
    /// Widths of `auxiliaryTopLeftArea` and `auxiliaryTopRightArea`: the menu bar beside the housing.
    var auxLeft: CGFloat?
    var auxRight: CGFloat?
}

/// Where the island sits on one display, and the sizes that follow from it.
///
/// Rectangles are in stage coordinates: x from the display's centre line, y down from its top edge.
struct IslandMetrics: Equatable, Sendable {
    enum Layout: Sendable {
        /// The bar hangs from the top edge and goes around the camera housing.
        case notch
        /// No housing: a capsule floating in the menu bar.
        case capsule
    }
    var layout: Layout
    /// Height of the bar: the housing's, or the capsule's.
    var bar: CGFloat
    /// From the display's top edge to the shape's: 0 with a notch.
    var top: CGFloat
    /// Width of the housing the bar goes around; 0 in a capsule.
    var notch: CGFloat
    /// Width of the island grown.
    var openWidth: CGFloat
    /// The display, so the shape never grows off it.
    var screen: CGSize

    /// The widest the bar's status line and dots may get before the text is cut. Beside a housing
    /// the menu bar's own items want the room; a capsule has the middle of the menu bar to itself.
    var maxTrailing: CGFloat { layout == .notch ? 230 : 280 }
    /// Narrow open width: the camera mirror alone.
    static let compactWidth: CGFloat = 248

    /// Concave corners where a hanging shape meets the display's edge, as the housing itself has.
    var flare: CGFloat { layout == .notch ? 6 : 0 }
    /// The mascot's circle in the bar. A capsule is too low for the notch's margins.
    var face: CGFloat { layout == .notch ? bar - 8 : bar - 4 }
    /// Notch: the ear that holds the face, and the empty one opposite.
    var ear: CGFloat { bar }
    /// Notch: from the housing to the status line. Capsule: from the face to it.
    var gap: CGFloat { layout == .notch ? 8 : 5 }
    /// Capsule: from the shape's edge to the face.
    var lead: CGFloat { 8 }
    /// After the status line.
    var trail: CGFloat { layout == .notch ? 12 : 11 }
    var closedRadius: CGFloat { layout == .notch ? min(12, bar / 2) : bar / 2 }

    /// The shape at rest around `trailing` points of status line or dots (0: nothing to say).
    func closed(trailing: CGFloat) -> CGRect {
        switch layout {
        case .notch:
            let right = max(ear, trailing > 0 ? gap + trailing + trail : 0)
            return CGRect(x: -(notch / 2 + ear + flare), y: 0, width: ear + notch + right + 2 * flare, height: bar)
        case .capsule:
            let width = trailing > 0 ? lead + face + gap + trailing + trail : face + 2 * (lead + 2)
            let even = (width / 2).rounded(.up) * 2   // centred on whole points
            return CGRect(x: -even / 2, y: top, width: even, height: bar)
        }
    }

    /// Height of the bar row. A capsule grown has room for air above the face that a closed one lacks.
    func header(open: Bool) -> CGFloat { layout == .capsule && open ? bar + 6 : bar }

    /// The shape grown: `content` points wide, with `sections` points under the bar. A capsule has
    /// no bar row when nothing is left to put in it.
    func open(content: CGFloat, sections: CGFloat, header: Bool) -> CGRect {
        let height = min((header ? self.header(open: true) : 0) + sections, stage.height - top - 8)
        return CGRect(x: -(content / 2 + flare), y: top, width: content + 2 * flare, height: height)
    }

    /// How far above the display the island's panel begins. To decide whose click it is, the window
    /// server reads a see-through window one pixel row above the pointer (measured on macOS 27),
    /// so a pointer pressed against the display's edge finds the island only in a row up there.
    ///
    /// ponytail: with another display arranged above this one, that row is the bottom row of the
    /// other display, faint and the island's for a click. Drop the overhang there if anyone notices.
    static let overhang: CGFloat = 1

    /// What the island answers to for a shape at `rect`: the shape, the few points between a
    /// floating capsule and the display's edge, where a pointer thrown at the edge comes to rest,
    /// and the overhang.
    func reach(_ rect: CGRect) -> CGRect {
        CGRect(x: rect.minX, y: -Self.overhang, width: rect.width, height: rect.maxY + Self.overhang)
    }

    /// The largest rectangle the shape can ever take: the SwiftUI stage is this big and never resizes.
    var stage: CGSize {
        let half = max(openWidth / 2, notch / 2 + max(ear, gap + maxTrailing + trail)) + flare + 8
        return CGSize(width: 2 * half.rounded(.up), height: min(screen.height, Self.maxStageHeight))
    }
    /// Taller than everything at once (a question, the chat and eight tiles) ever gets.
    static let maxStageHeight: CGFloat = 900
}

enum NotchGeometry {
    static let openWidth: CGFloat = 420

    /// - Parameter fallbackBar: the menu bar's height when the display reports none (it hides itself).
    static func metrics(for screen: ScreenFacts, fallbackBar: CGFloat = 24) -> IslandMetrics {
        if screen.safeTop > 0, let left = screen.auxLeft, let right = screen.auxRight, screen.size.width - left - right > 0 {
            // ponytail: a camera island (a pill detached from the edge) is drawn as a notch, which always
            // covers it; a capsule around the pill needs its exact rectangle (the private bezelPath).
            let notch = ((screen.size.width - left - right) / 2).rounded(.up) * 2
            // Wider than usual only when the housing leaves no room for the face beside it.
            let open = max(openWidth, notch + 2 * (screen.safeTop + Dim.pad))
            return IslandMetrics(layout: .notch, bar: screen.safeTop, top: 0, notch: notch, openWidth: open, screen: screen.size)
        }
        let menuBar = screen.menuBar > 0 ? screen.menuBar : fallbackBar
        let bar = max(22, menuBar - 6)
        let top = max(0, ((menuBar - bar) / 2).rounded(.down))
        return IslandMetrics(layout: .capsule, bar: bar, top: top, notch: 0, openWidth: openWidth, screen: screen.size)
    }
}

extension NSScreen {
    var facts: ScreenFacts {
        ScreenFacts(size: frame.size, menuBar: frame.maxY - visibleFrame.maxY, safeTop: safeAreaInsets.top,
                    auxLeft: auxiliaryTopLeftArea?.width, auxRight: auxiliaryTopRightArea?.width)
    }

    var islandMetrics: IslandMetrics {
        // An external display's menu bar: 30 pt since macOS 26, 24 pt before.
        if #available(macOS 26, *) { return NotchGeometry.metrics(for: facts, fallbackBar: 30) }
        return NotchGeometry.metrics(for: facts)
    }

    private var isBuiltIn: Bool {
        guard let id = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return false }
        return CGDisplayIsBuiltin(id.uint32Value) != 0
    }

    /// The display the island lives on. `setting` is `Settings.display`: "builtin" is the Mac's own
    /// while it is on; anything else, and a closed lid, is the display with the menu bar.
    static func island(_ setting: String) -> NSScreen? {
        if setting == "builtin", let own = screens.first(where: \.isBuiltIn) { return own }
        return screens.first
    }

    /// The stage's centre line, on a whole point so nothing lands between pixels.
    var centreX: CGFloat { frame.midX.rounded(.down) }

    /// A stage rectangle (x from the centre line, y down from the top) in global coordinates.
    func global(_ stage: CGRect) -> CGRect {
        CGRect(x: centreX + stage.minX, y: frame.maxY - stage.maxY, width: stage.width, height: stage.height)
    }
}
