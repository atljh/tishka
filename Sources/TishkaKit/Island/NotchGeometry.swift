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

/// Where the island sits on one display, and the sizes that follow from it and from the form he takes.
///
/// Rectangles are in stage coordinates: x from the display's centre line, y down from its top edge.
struct IslandMetrics: Equatable, Sendable {
    enum Layout: String, Sendable, CaseIterable {
        /// The bar hangs from the top edge and goes around the camera housing.
        case notch
        /// The camera sits in macOS' own island, a little below the edge. That one lies over every window, whatever its level,
        /// and grows with music, a timer, the microphone in use. He floats right beside it, as high as it is, wherever it ends;
        /// the bar goes around it only while there is something to say.
        case island
        /// No housing: a capsule floating in the menu bar.
        case capsule
    }
    var layout: Layout
    /// Height of the bar: the housing's, or the capsule's.
    var bar: CGFloat
    /// From the display's top edge to the shape's: 0 with a notch.
    var top: CGFloat
    /// Width of the camera housing, or of the room to leave for macOS' island with the microphone on; 0 in a capsule.
    var housing: CGFloat
    /// Points of this display for one of the mode macOS' island was measured in.
    var unit: CGFloat = 1
    /// macOS' island from end to end, as far as he knows, with the camera at 0.
    var island: ClosedRange<CGFloat> = 0...0
    /// Between its end and him.
    var air: CGFloat { (8 * unit).rounded() }
    /// To either side it is never shorter than this,
    var shortest: CGFloat { (30 * unit).rounded() }
    /// and he does not look for it any further out than this.
    var farthest: CGFloat { (136 * unit).rounded() }
    /// What he takes it for where nothing tells, and before his own microphone makes it grow.
    var wide: ClosedRange<CGFloat> { let half = max(0, housing / 2 - air); return -half...half }
    /// What he leaves free on either side of the camera. The bar goes around it.
    var left: CGFloat { layout == .island ? air - island.lowerBound : housing / 2 }
    var right: CGFloat { layout == .island ? island.upperBound + air : housing / 2 }
    /// Width of the island grown.
    var openWidth: CGFloat
    /// The display, so the shape never grows off it.
    var screen: CGSize
    /// How wide he is for his height (`MascotForm.aspect`).
    var aspect: CGFloat = 1
    /// How far the shape grown reaches above the closed one. macOS' island grows a little all round under the pointer, and
    /// would stick out of a card that is no higher.
    var rise: CGFloat = 0

    /// Where macOS' own island can be before he hears of it. It lies over anything of his.
    var systemsIsland: CGRect? {
        let (left, right) = (max(left, housing / 2), max(right, housing / 2))
        return layout == .island ? CGRect(x: -left, y: 0, width: left + right, height: top + bar + rise) : nil
    }

    /// The widest the bar's status line may get before the text is cut. Beside a housing
    /// the menu bar's own items want the room; a capsule has the middle of the menu bar to itself.
    var maxTrailing: CGFloat { layout == .capsule ? 280 : 230 }
    /// Narrow open width: the camera mirror alone.
    static let compactWidth: CGFloat = 248

    /// Concave corners where a hanging shape meets the display's edge, as the housing itself has.
    var flare: CGFloat { layout == .notch ? 6 : 0 }
    /// The mascot's box in the bar. A capsule is too low for the notch's margins.
    var face: CGSize { box(layout == .capsule ? bar - 4 : bar - 8) }
    /// The mascot's box in a question card.
    var cardFace: CGSize { box(Dim.cardFace) }
    private func box(_ height: CGFloat) -> CGSize { CGSize(width: height * aspect, height: height) }
    /// Beside a housing: the ear that holds the face, and with a notch the empty one opposite.
    var ear: CGFloat { face.width + 8 }
    /// From the housing to the status line. Capsule: from the face to it.
    var gap: CGFloat { layout == .capsule ? 5 : 8 }
    /// Capsule: from the shape's edge to the face.
    var lead: CGFloat { 8 }
    /// After the status line.
    var trail: CGFloat { layout == .capsule ? 11 : layout == .island ? 16 : 12 }
    var closedRadius: CGFloat { layout == .notch ? min(12, bar / 2) : bar / 2 }

    /// The shape at rest around `trailing` points of status line (0: nothing to say).
    func closed(trailing: CGFloat) -> CGRect {
        switch layout {
        case .notch:
            let line = max(ear, trailing > 0 ? gap + trailing + trail : 0)
            return CGRect(x: -(left + ear + flare), y: 0, width: ear + housing + line + 2 * flare, height: bar)
        case .island:
            // At rest he is all there is of him: macOS' island stays the user's to click, and to pull Spotlight from.
            return CGRect(x: -(left + ear), y: top, width: trailing > 0 ? ear + left + right + gap + trailing + trail : ear, height: bar)
        case .capsule:
            let width = trailing > 0 ? lead + face.width + gap + trailing + trail : face.width + 2 * (lead + 2)
            let even = (width / 2).rounded(.up) * 2   // centred on whole points
            return CGRect(x: -even / 2, y: top, width: even, height: bar)
        }
    }

    /// Height of the bar row. A capsule grown has room for air above the face that a closed one lacks.
    func header(open: Bool) -> CGFloat { open ? bar + (layout == .capsule ? 6 : 2 * rise) : bar }

    /// The shape grown out of `closed`: `content` points wide, and as tall as `sections` says what hangs under the
    /// bar is at the width it gets. A capsule has no bar row when nothing is left to put in it.
    ///
    /// Where the bar reaches further, as a long line beside a housing does, the grown shape reaches as far. Growing must
    /// never leave a resting pointer outside: the island would fold, come back under the pointer and open again, for ever.
    func open(from closed: CGRect, content: CGFloat, header: Bool, sections: (CGFloat) -> CGFloat) -> CGRect {
        let half = max(content / 2, max(left, right) + ear) + flare   // as far to the right of a housing as to the left
        var rect = closed.union(CGRect(x: -half, y: top - rise, width: 2 * half, height: bar))
        rect.size.height = min((header ? self.header(open: true) : 0) + sections(rect.width - 2 * flare), tallest)
        return rect
    }
    /// The shape at its tallest: it ends a little above the display's bottom edge.
    var tallest: CGFloat { stage.height - top - 8 }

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
        let side = layout == .island ? farthest + air : housing / 2
        let half = max(openWidth / 2, side + max(ear, gap + maxTrailing + trail)) + flare + 8
        return CGSize(width: 2 * half.rounded(.up), height: min(screen.height, Self.maxStageHeight))
    }
    /// Taller than everything at once (a question, the chat and eight tiles) ever gets.
    static let maxStageHeight: CGFloat = 900
}

enum NotchGeometry {
    static let openWidth: CGFloat = 420

    /// - Parameters:
    ///   - fallbackBar: the menu bar's height when the display reports none (it hides itself).
    ///   - aspect: `MascotForm.aspect` of the form he takes.
    static func metrics(for screen: ScreenFacts, fallbackBar: CGFloat = 24, aspect: CGFloat = 1) -> IslandMetrics {
        if screen.safeTop > 0, let left = screen.auxLeft, let right = screen.auxRight, case let gap = screen.size.width - left - right, gap > 0 {
            var metrics = IslandMetrics(layout: .notch, bar: screen.safeTop, top: 0, housing: (gap / 2).rounded(.up) * 2, openWidth: openWidth,
                                        screen: screen.size, aspect: aspect)
            // A notch is about six times as wide as it is deep, the camera island of the MacBook Pro of late 2026 one and a half
            // times. Measured there, with 40 pt from the edge to the camera's lower end: macOS' island begins 6.5 below the edge,
            // is 33 high, reaches up to 77 to a side with the microphone on, and grows by 4 all round under the pointer. All of
            // it scales with the display's mode.
            if gap < 3 * screen.safeTop {
                let unit = screen.safeTop / 40
                metrics.layout = .island
                metrics.unit = unit
                metrics.bar = (17 * unit).rounded() * 2
                metrics.top = (23 * unit).rounded() - metrics.bar / 2
                metrics.housing = (84 * unit).rounded(.up) * 2
                metrics.island = metrics.wide
                metrics.rise = metrics.top - (2.5 * unit).rounded(.down)
            }
            // Wider than usual only when the housing leaves no room for the face beside it.
            metrics.openWidth = max(openWidth, metrics.housing + 2 * (metrics.ear + Dim.pad))
            return metrics
        }
        let menuBar = screen.menuBar > 0 ? screen.menuBar : fallbackBar
        let bar = max(22, menuBar - 6)
        let top = max(0, ((menuBar - bar) / 2).rounded(.down))
        return IslandMetrics(layout: .capsule, bar: bar, top: top, housing: 0, openWidth: openWidth, screen: screen.size, aspect: aspect)
    }
}

extension ClosedRange {
    /// Both, and what lies between them.
    func joined(with other: Self) -> Self { Swift.min(lowerBound, other.lowerBound)...Swift.max(upperBound, other.upperBound) }
}

extension NSScreen {
    var facts: ScreenFacts {
        ScreenFacts(size: frame.size, menuBar: frame.maxY - visibleFrame.maxY, safeTop: safeAreaInsets.top,
                    auxLeft: auxiliaryTopLeftArea?.width, auxRight: auxiliaryTopRightArea?.width)
    }

    func islandMetrics(aspect: CGFloat = 1) -> IslandMetrics {
        // An external display's menu bar: 30 pt since macOS 26, 24 pt before.
        if #available(macOS 26, *) { return NotchGeometry.metrics(for: facts, fallbackBar: 30, aspect: aspect) }
        return NotchGeometry.metrics(for: facts, aspect: aspect)
    }

    var isBuiltIn: Bool {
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
