import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The letters on the island. The system has the fonts, so a shell measures and draws them; everything else is drawn here.
@MainActor public protocol IslandLetters: AnyObject {
    /// The room `text` takes, in points: at most `width` wide and `lines` high.
    func size(of text: String, _ font: IslandFont, width: Double, lines: Int) -> CGSize
    /// `text` drawn into a box `width` by `height` pixels, cut with an ellipsis where it does not fit. One byte a pixel: how much of
    /// it the letters cover. nil when that cannot be had.
    func mask(of text: String, _ font: IslandFont, width: Int, height: Int, scale: Double, lines: Int) -> [UInt8]?
}

public struct IslandFont: Sendable, Hashable {
    public enum Weight: Sendable { case regular, medium, semibold }
    public var size: Double, weight: Weight
    public init(_ size: Double, _ weight: Weight = .regular) { self.size = size; self.weight = weight }
}

/// The island for one snapshot, laid out: its shape, what is on it and where, and what a click there means. Points, y down,
/// from the shape's own top left corner. For the shells that have no SwiftUI; it follows the same measures (docs/DESIGN.md,
/// "The island's look") and hangs from the display's edge, for there is no menu bar to float in.
///
/// It knows what Tishka does in those shells: sessions. A chat, his hands and the camera are not drawn yet.
public struct IslandPicture: Equatable, Sendable {
    /// What is under the pointer.
    public enum Target: Equatable, Sendable {
        case question, tile(String), dismiss(String)

        public var action: IslandAction {
            switch self {
            case .question: .openQuestion
            case .tile(let id): .openTile(id)
            case .dismiss(let id): .dismissTile(id)
            }
        }
    }
    struct Words: Equatable, Sendable {
        var text: String, box: CGRect, font: IslandFont, color: RGBA, lines = 1
    }
    struct Spot: Equatable, Sendable { var box: CGRect, target: Target }

    public private(set) var size = CGSize.zero
    /// The mascot's box.
    public private(set) var face = CGRect.zero
    /// Of its lower corners.
    public private(set) var cornerRadius = Self.closedRadius
    private(set) var asking = false
    private(set) var shapes: [Mark] = []
    private(set) var words: [Words] = []
    private(set) var spots: [Spot] = []

    /// A drawing in one colour. Kept as data, so that two pictures can be told apart.
    struct Mark: Equatable, Sendable { var path: VectorPath, color: RGBA, stroke: Double? }

    // MARK: Measures

    static let bar = 28.0, flare = 6.0, closedRadius = 12.0, openRadius = 24.0, openWidth = 420.0
    static let pad = 14.0, lead = 8.0, gap = 5.0, trail = 11.0, row = 44.0, bleed = 8.0, cardFace = 52.0, control = 28.0
    static let widestLine = 280.0

    static let primary = RGBA.white, secondary = RGBA.white.opacity(0.6), tertiary = RGBA.white.opacity(0.35)
    static let fill = RGBA.white.opacity(0.13), hover = RGBA.white.opacity(0.08), hairline = RGBA.white.opacity(0.1)

    static func color(_ tint: Tint) -> RGBA {
        switch tint {
        case .neutral: secondary
        case .accent: RGBA(hex: 0x0A84FF)
        case .working, .meeting: MoodColor.working
        case .listening: MoodColor.listening
        case .done: MoodColor.done
        case .attention: MoodColor.needsYou
        case .failed: MoodColor.failed
        case .focus: RGBA(hex: 0xBF5AF2)
        case .music: RGBA(hex: 0xFF375F)
        }
    }

    /// `hsl(hue, 70 %, 55 %)`, as on the Mac.
    static func project(hue: Double) -> RGBA { RGBA(0.865, 0.235, 0.235).shifted(hue: hue) }

    // MARK: Laying out

    /// - Parameters:
    ///   - aspect: how wide the mascot is for his height.
    ///   - pointer: what the pointer is on.
    ///   - widest: the display's width.
    ///   - tallest: the display's height. Rows that would reach past it are left out.
    @MainActor public init(_ snapshot: IslandSnapshot, aspect: Double = 1, pointer: Target? = nil, letters: any IslandLetters,
                           widest: Double = 4000, tallest: Double = 4000) {
        let small = CGSize(width: (Self.bar - 4) * aspect, height: Self.bar - 4)
        let open = snapshot.question != nil || snapshot.revealed
        let room = min(Self.openWidth, widest) - 2 * Self.flare
        var y = 0.0

        if let question = snapshot.question {
            asking = true
            face = CGRect(x: Self.flare + Self.pad, y: Self.pad, width: Self.cardFace * aspect, height: Self.cardFace)
            y = card(question, others: snapshot.waitingCount - 1, room: room, letters) + Self.pad
        } else {
            let head = open ? Self.bar + 6 : Self.bar
            let inset = Self.flare + (open ? Self.pad - 2 : Self.lead)
            face = CGRect(x: inset, y: (head - small.height) / 2, width: small.width, height: small.height)
            var right = Double(face.maxX) + Self.lead + 2
            if let line = snapshot.line {
                let limit = min(Self.widestLine, room - inset - Double(small.width) - Self.gap - Self.trail)
                right = status(line, x: Double(face.maxX) + Self.gap, head: head, limit: limit, letters) + Self.trail
            } else if !open {
                face.origin.x = Self.flare + Self.lead + 2
                right = Double(face.maxX) + Self.lead + 2
            }
            size.width = right + Self.flare
            y = head
        }
        if open {
            size.width = max(size.width, room + 2 * Self.flare)
            cornerRadius = Self.openRadius
            if snapshot.revealed {
                if asking { rule(y); y += 6 } else { y += 2 }
                y = tiles(snapshot, y, pointer, tallest: tallest, letters) + 8
            }
        }
        size.height = y
        size.width = (size.width / 2).rounded(.up) * 2   // centred on whole points
    }

    private mutating func rule(_ y: Double) {
        fill(CGRect(x: Self.flare + Self.pad, y: y, width: Double(size.width == 0 ? Self.openWidth : size.width) - 2 * (Self.flare + Self.pad), height: 1), 0, Self.hairline)
    }

    /// The status line. Returns where it ends.
    @MainActor private mutating func status(_ line: StatusLine, x: Double, head: Double, limit: Double, _ letters: any IslandLetters) -> Double {
        let tint = Self.color(line.tint), loud = line.tint == .attention || line.tint == .failed
        glyph(Glyph(line.icon), in: CGRect(x: x, y: head / 2 - 7, width: 14, height: 14), tint)
        var end = x + 19
        let small = IslandFont(11, .medium), font = IslandFont(12, .semibold)
        let meta = (line.meta ?? "").isEmpty ? nil : line.meta.map { ($0, letters.size(of: $0, small, width: 120, lines: 1)) }
        let left = limit - 19 - (meta.map { Double($0.1.width) + 6 } ?? 0)
        let size = letters.size(of: line.text, font, width: left, lines: 1)
        write(line.text, font, loud ? tint : line.kind == .asleep ? Self.secondary : Self.primary, x: end, middle: head / 2, size)
        end += Double(size.width)
        if let (text, size) = meta {
            write(text, small, Self.secondary, x: end + 6, middle: head / 2, size)
            end += 6 + Double(size.width)
        }
        return end
    }

    /// The question's card. Returns where it ends.
    @MainActor private mutating func card(_ question: Question, others: Int, room: Double, _ letters: any IslandLetters) -> Double {
        let x = Double(face.maxX) + 12, right = Self.flare + room - Self.pad, width = right - x
        var y = Self.pad, titleWidth = width
        let title = IslandFont(12, .semibold), more = IslandFont(11, .medium), body = IslandFont(15, .semibold)
        if others > 0 {
            let text = tr("+\(others) more", "и ещё \(others)"), size = letters.size(of: text, more, width: width / 2, lines: 1)
            write(text, more, Self.tertiary, x: right - Double(size.width), middle: y + 8, size)
            titleWidth -= Double(size.width) + 8
        }
        let head = letters.size(of: question.title, title, width: titleWidth, lines: 1)
        write(question.title, title, Self.secondary, x: x, middle: y + 8, head)
        y += 18
        let said = question.text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let size = letters.size(of: said, body, width: width, lines: 3)
        words.append(Words(text: said, box: CGRect(x: x, y: y, width: width, height: Double(size.height)), font: body, color: Self.primary, lines: 3))
        y += Double(size.height)
        if case .open = question.kind {
            let label = tr("Open", "Открыть"), font = IslandFont(13, .semibold), text = letters.size(of: label, font, width: width, lines: 1)
            let pill = CGRect(x: right - Double(text.width) - 26, y: y + 12, width: Double(text.width) + 26, height: Self.control)
            fill(pill, Self.control / 2, Self.color(.accent))
            write(label, font, Self.primary, x: Double(pill.minX) + 13, middle: Double(pill.midY), text)
            y = Double(pill.maxY)
            // All of the card, not the pill alone.
            spots.append(Spot(box: CGRect(x: Self.flare, y: 0, width: room, height: y + Self.pad), target: .question))
        }
        return max(y, Self.pad + Self.cardFace)
    }

    /// The sessions, one row each, under their summary. Returns where they end.
    @MainActor private mutating func tiles(_ snapshot: IslandSnapshot, _ top: Double, _ pointer: Target?, tallest: Double, _ letters: any IslandLetters) -> Double {
        var y = top
        let left = Self.flare + Self.pad, width = Double(size.width) - 2 * left
        if !snapshot.summary.isEmpty {
            let font = IslandFont(10.5, .semibold), text = snapshot.summary.uppercased()
            write(text, font, Self.tertiary, x: left, middle: y + 11, letters.size(of: text, font, width: width, lines: 1))
            y += 22
        }
        for tile in snapshot.tiles where y + Self.row + 8 <= tallest {
            let box = CGRect(x: left - Self.bleed, y: y + 2, width: width + 2 * Self.bleed, height: Self.row - 4), middle = Double(box.midY)
            let on = pointer == .tile(tile.id) || pointer == .dismiss(tile.id), tint = Self.color(tile.tint)
            // At rest with nothing to report: there, and no more than that.
            let dim = tile.kind == .idle && !on ? 0.55 : 1
            if on { fill(box, 10, Self.hover) }
            if tile.emphasized { shapes.append(Mark(path: Self.rounded(box.insetBy(dx: 0.5, dy: 0.5), 9.5), color: tint.opacity(0.5), stroke: 1)) }
            spots.append(Spot(box: box, target: .tile(tile.id)))
            switch tile.mark {
            case .dot(let hue):
                var dot = VectorPath()
                dot.addCircle(center: CGPoint(x: left + 8, y: middle), radius: 4)
                shapes.append(Mark(path: dot, color: Self.project(hue: hue).opacity(dim), stroke: nil))
            case .icon(let icon):
                glyph(Glyph(icon), in: CGRect(x: left, y: middle - 8, width: 16, height: 16), tint.opacity(dim))
            }
            var right = Double(box.maxX) - Self.bleed
            if on, tile.dismissible {
                let cross = CGRect(x: right - 18, y: middle - 9, width: 18, height: 18)
                fill(cross, 9, Self.fill)
                glyph(.cross, in: cross.insetBy(dx: 3, dy: 3), Self.secondary)
                spots.append(Spot(box: cross.insetBy(dx: -4, dy: -4), target: .dismiss(tile.id)))
                right -= 28
            }
            let x = left + 26, statusFont = IslandFont(11.5, .medium)
            let status = letters.size(of: tile.status, statusFont, width: max(0, right - x - 160), lines: 1)
            write(tile.status, statusFont, tint.opacity(dim), x: right - Double(status.width), middle: middle, status)
            let room = right - Double(status.width) - 10 - x
            let second = [tile.subtitle, tile.activity].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            let titleFont = IslandFont(13, .semibold), secondFont = IslandFont(11)
            write(tile.title, titleFont, Self.primary.opacity(dim), x: x, middle: second.isEmpty ? middle : middle - 8, letters.size(of: tile.title, titleFont, width: room, lines: 1))
            if !second.isEmpty {
                write(second, secondFont, Self.secondary.opacity(dim), x: x, middle: middle + 8.5, letters.size(of: second, secondFont, width: room, lines: 1))
            }
            y += Self.row
        }
        return y
    }

    private mutating func write(_ text: String, _ font: IslandFont, _ color: RGBA, x: Double, middle: Double, _ size: CGSize) {
        guard !text.isEmpty, size.width > 0 else { return }
        words.append(Words(text: text, box: CGRect(x: x, y: middle - Double(size.height) / 2, width: Double(size.width), height: Double(size.height)), font: font, color: color))
    }

    private mutating func fill(_ box: CGRect, _ radius: Double, _ color: RGBA) { shapes.append(Mark(path: Self.rounded(box, radius), color: color, stroke: nil)) }

    static func rounded(_ box: CGRect, _ radius: Double) -> VectorPath {
        let r = min(radius, Double(box.width) / 2, Double(box.height) / 2)
        guard r > 0 else { return VectorPath { $0.addRect(box) } }
        let (x0, y0, x1, y1) = (Double(box.minX), Double(box.minY), Double(box.maxX), Double(box.maxY))
        return VectorPath {
            $0.addArc(center: CGPoint(x: x1 - r, y: y0 + r), radius: r, startAngle: -.pi / 2, endAngle: 0)
            $0.addArc(center: CGPoint(x: x1 - r, y: y1 - r), radius: r, startAngle: 0, endAngle: .pi / 2)
            $0.addArc(center: CGPoint(x: x0 + r, y: y1 - r), radius: r, startAngle: .pi / 2, endAngle: .pi)
            $0.addArc(center: CGPoint(x: x0 + r, y: y0 + r), radius: r, startAngle: .pi, endAngle: 1.5 * .pi)
            $0.closeSubpath()
        }
    }

    // MARK: The pointer

    /// What a click at `point` is for. The last one drawn is on top.
    public func target(at point: CGPoint) -> Target? { spots.last { $0.box.contains(point) }?.target }
}

// MARK: - The shape

extension IslandPicture {
    /// The island's outline, hanging from the top edge: concave corners where it meets the edge, round ones below.
    /// - Parameter closed: with the stretch along the edge itself.
    static func outline(width: Double, height: Double, radius: Double, closed: Bool = true) -> VectorPath {
        let f = min(flare, width / 4, height / 2), r = max(0, min(radius, (width - 2 * f) / 2, height - f))
        return VectorPath {
            $0.move(to: .zero)
            $0.addArc(center: CGPoint(x: 0, y: f), radius: f, startAngle: -.pi / 2, endAngle: 0)
            $0.addLine(to: CGPoint(x: f, y: height - r))
            $0.addArc(center: CGPoint(x: f + r, y: height - r), radius: r, startAngle: .pi, endAngle: .pi / 2)
            $0.addArc(center: CGPoint(x: width - f - r, y: height - r), radius: r, startAngle: .pi / 2, endAngle: 0)
            $0.addLine(to: CGPoint(x: width - f, y: f))
            $0.addArc(center: CGPoint(x: width, y: f), radius: f, startAngle: .pi, endAngle: 1.5 * .pi)
            if closed { $0.closeSubpath() }
        }
    }
}

// MARK: - Glyphs

/// The small signs, drawn by hand: no font has them on every system.
/// ponytail: only those a coding session can bring up. The rest are a dot until the feature they belong to is there.
enum Glyph {
    case dot, check, cross, exclamation, moon, search, bubble, pullRequest, failed, hammer, folded, unfolded

    init(_ icon: LineIcon) {
        self = switch icon {
        case .check: .check
        case .xmark: .cross
        case .exclamation: .exclamation
        case .moon: .moon
        case .search: .search
        case .dot, .bolt, .clock, .glass, .figure, .note, .timer, .mic, .pencil: .dot
        }
    }

    init(_ icon: TileIcon) {
        self = switch icon {
        case .question: .bubble
        case .pullRequest: .pullRequest
        case .failed: .failed
        case .hammer: .hammer
        case .moon: .moon
        case .folded: .folded
        case .unfolded: .unfolded
        case .shield, .cursor, .calendar, .play, .pause: .dot
        }
    }

    /// In a box 16 by 16. `stroke`: the width of the pen; nil fills.
    var parts: [(path: VectorPath, stroke: Double?)] {
        func circle(_ x: Double, _ y: Double, _ r: Double) -> VectorPath { VectorPath { $0.addCircle(center: CGPoint(x: x, y: y), radius: r) } }
        func lines(_ points: (Double, Double)...) -> VectorPath { VectorPath { $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }) } }
        switch self {
        case .dot: return [(circle(8, 8, 2.9), nil)]
        case .check: return [(lines((3.4, 8.6), (6.6, 11.8), (12.6, 4.6)), 2.1)]
        case .cross: return [(lines((4.4, 4.4), (11.6, 11.6)), 1.9), (lines((11.6, 4.4), (4.4, 11.6)), 1.9)]
        case .exclamation: return [(lines((8, 3.2), (8, 8.8)), 2.4), (circle(8, 12.6, 1.4), nil)]
        case .search: return [(circle(7, 7, 4), 1.9), (lines((10.2, 10.2), (13.2, 13.2)), 1.9)]
        case .moon:
            // What a second circle leaves of the first.
            return [(VectorPath {
                $0.addArc(center: CGPoint(x: 8, y: 8), radius: 5.6, startAngle: -0.32 * .pi, endAngle: 0.82 * .pi)
                $0.addArc(center: CGPoint(x: 5.6, y: 5.4), radius: 5.2, startAngle: 0.72 * .pi, endAngle: -0.2 * .pi)
                $0.closeSubpath()
            }, nil)]
        case .bubble:
            return [(IslandPicture.rounded(CGRect(x: 1.8, y: 2.4, width: 12.4, height: 9.2), 3.4), nil), (VectorPath {
                $0.addLines([CGPoint(x: 4, y: 10.6), CGPoint(x: 4, y: 14.4), CGPoint(x: 8.4, y: 11)])
                $0.closeSubpath()
            }, nil)]
        case .pullRequest:
            return [(circle(4.2, 3.8, 1.7), 1.5), (circle(4.2, 12.2, 1.7), 1.5), (circle(11.8, 12.2, 1.7), 1.5), (lines((4.2, 5.6), (4.2, 10.4)), 1.5),
                    (VectorPath { $0.move(to: CGPoint(x: 11.8, y: 10.4)); $0.addLine(to: CGPoint(x: 11.8, y: 6.4)); $0.addQuadCurve(to: CGPoint(x: 9.4, y: 3.8), control: CGPoint(x: 11.8, y: 3.8)); $0.addLine(to: CGPoint(x: 7.8, y: 3.8)) }, 1.5)]
        case .failed: return [(circle(8, 8, 5.9), 1.7), (lines((5.9, 5.9), (10.1, 10.1)), 1.7), (lines((10.1, 5.9), (5.9, 10.1)), 1.7)]
        case .folded: return [(lines((6.2, 4), (10.2, 8), (6.2, 12)), 1.9)]
        case .unfolded: return [(lines((4, 6.2), (8, 10.2), (12, 6.2)), 1.9)]
        case .hammer: return [(lines((3.2, 13), (8.6, 7.4)), 2.2), (lines((6.4, 3.4), (12.4, 9.2)), 3.4)]
        }
    }
}

private extension IslandPicture {
    mutating func glyph(_ glyph: Glyph, in box: CGRect, _ color: RGBA) {
        let k = Double(box.width) / 16, place = Affine.scale(k, k).then(.translation(Double(box.minX), Double(box.minY)))
        for part in glyph.parts { shapes.append(Mark(path: part.path.applying(place), color: color, stroke: part.stroke.map { $0 * k })) }
    }
}
