import AppKit
import SwiftUI
import TishkaCore

/// Draws the island offscreen: for the README, for a debug menu, and for looking at every state
/// without putting a window on screen. The views are the panel's own, with stand-ins where
/// offscreen drawing has none (the text field, a scrolling reply, the camera).
public enum IslandRenderer {
    /// What a snapshot does not say but a picture needs.
    public struct Options: Sendable {
        /// The moment to draw: the mascot's pose and a confirm's countdown depend on it.
        public var now = Date()
        /// The microphone's loudness, 0…1.
        public var level = 0.0
        /// A tile to draw as if the pointer were on it.
        public var hoveredTile: String?
        /// Increase Contrast.
        public var strongContrast = false
        /// His look, and which key the hint row names.
        public var settings = TishkaCore.Settings()   // not SwiftUI's scene of that name
        public init() {}
    }

    /// A PNG of the island showing `snapshot`.
    /// - Parameters:
    ///   - notch: around a MacBook's notch, or as the capsule of a display without one.
    ///   - scale: pixels per point.
    ///   - backdrop: draw the top of a screen behind it (wallpaper, menu bar, the notch itself);
    ///     otherwise the picture is the shape alone on a transparent background.
    @MainActor public static func png(_ snapshot: IslandSnapshot, notch: Bool, scale: Double,
                                      backdrop: Bool = false, options: Options = Options()) -> Data? {
        guard let image = image(snapshot, notch: notch, scale: scale, backdrop: backdrop, options: options) else { return nil }
        return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    /// The two displays pictures are drawn for: a 14-inch MacBook Pro, and an external display on macOS 26 or later.
    static func metrics(notch: Bool, aspect: CGFloat = 1) -> IslandMetrics {
        notch
            ? NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1512, height: 982), menuBar: 32, safeTop: 32, auxLeft: 663.5, auxRight: 663.5), aspect: aspect)
            : NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 2560, height: 1440), menuBar: 30), aspect: aspect)
    }

    @MainActor static func image(_ snapshot: IslandSnapshot, notch: Bool, scale: Double, backdrop: Bool, options: Options) -> CGImage? {
        let metrics = metrics(notch: notch, aspect: options.settings.look.form.aspect)
        var ctx = IslandContext(metrics: metrics)
        ctx.now = options.now
        ctx.level = options.level
        ctx.settings = options.settings
        let place = IslandLayout.place(snapshot, ctx: ctx)
        // Wide enough that a notch's ears stay clear of the menu bar's ends, as on the real display.
        let width = backdrop ? max(metrics.stage.width, metrics.layout == .notch ? 1100 : 920) : metrics.stage.width
        let canvas = CGSize(width: width, height: (place.rect.maxY + (backdrop ? 44 : 0)).rounded(.up))
        let island = IslandView(snapshot: snapshot, place: place, ctx: ctx, canvas: canvas, hoveredTile: options.hoveredTile)
            .environment(\.ink, Ink(strong: options.strongContrast))
            .environment(\.colorScheme, .dark)
        let renderer = ImageRenderer(content: ZStack(alignment: .top) {
            if backdrop { ScreenBackdrop(metrics: metrics).frame(width: canvas.width, height: canvas.height) }
            island
            if backdrop, metrics.layout == .notch { CameraLens().offset(y: metrics.bar / 2 - 5) }
        })
        renderer.scale = scale
        renderer.isOpaque = false
        guard let image = renderer.cgImage else { return nil }
        if backdrop { return image }
        // The shape alone: cut the stage down to it.
        let rect = place.rect.offsetBy(dx: canvas.width / 2, dy: 0)
        let pixels = CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale).integral
        return image.cropping(to: pixels)
    }
}

/// The top of a Mac's screen, enough of it to show where the island lives.
struct ScreenBackdrop: View {
    var metrics: IslandMetrics

    var body: some View {
        let bar = metrics.layout == .notch ? metrics.bar : metrics.bar + 2 * metrics.top
        ZStack(alignment: .top) {
            LinearGradient(colors: [RGBA(hex: 0xA9C6F5).color, RGBA(hex: 0xC9B8EE).color, RGBA(hex: 0xF3C4C0).color],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [RGBA(hex: 0xFFE3B8, alpha: 0.8).color, .clear], center: UnitPoint(x: 0.85, y: 0.9), startRadius: 0, endRadius: 320)
            RadialGradient(colors: [RGBA(hex: 0x7FA8F0, alpha: 0.7).color, .clear], center: UnitPoint(x: 0.1, y: 0.2), startRadius: 0, endRadius: 300)
            HStack(spacing: 16) {
                Image(systemName: "apple.logo").font(.system(size: 14, weight: .medium))
                Text(verbatim: "Finder").fontWeight(.bold)
                Text(verbatim: tr("File", "Файл"))
                Text(verbatim: tr("Edit", "Правка"))
                Text(verbatim: tr("View", "Вид"))
                Spacer()
                Image(systemName: "wifi")
                Image(systemName: "battery.75percent").font(.system(size: 15))
                Image(systemName: "switch.2")
                Text(verbatim: tr("Thu 24 Dec  16:04", "Чт 24 дек.  16:04")).monospacedDigit()
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Color.black.opacity(0.82))
            .padding(.horizontal, 18)
            .frame(height: bar)
            .background(Color.white.opacity(0.42))
            if metrics.layout == .notch {
                // The camera housing itself, which the island's bar goes around.
                IslandShape(flare: 5, radius: 9).fill(.black).frame(width: metrics.notch + 10, height: metrics.bar)
            }
        }
        .environment(\.colorScheme, .light)
    }
}

/// The camera in the housing: the one thing that tells the housing from the island around it.
private struct CameraLens: View {
    var body: some View {
        Circle().fill(RGBA(hex: 0x10131F).color)
            .overlay(Circle().fill(RGBA(hex: 0x2B3350).color).frame(width: 3.5, height: 3.5))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5))
            .frame(width: 10, height: 10)
    }
}
