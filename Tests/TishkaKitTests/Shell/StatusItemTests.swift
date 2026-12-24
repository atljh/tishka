import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

/// No status item is ever put in the menu bar here: the icon is drawn offscreen and the menu is built, not shown.
@MainActor @Suite struct StatusItemTests {
    /// The icon drawn into a bitmap of our own, `scale` pixels per point. Returns the alpha at a point given in points, y up.
    private func alpha(scale: Int) throws -> (_ x: Double, _ y: Double) -> Double {
        let side = 18 * scale
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = NSSize(width: 18, height: 18)
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        StatusIcon.image.draw(in: NSRect(x: 0, y: 0, width: 18, height: 18))
        context.flushGraphics()
        NSGraphicsContext.restoreGraphicsState()
        return { x, y in
            // Bitmap rows run top down.
            Double(bitmap.colorAt(x: Int(x * Double(scale)), y: side - 1 - Int(y * Double(scale)))?.alphaComponent ?? -1)
        }
    }

    @Test func theIconIsATemplateSoTheMenuBarTintsIt() {
        #expect(StatusIcon.image.isTemplate)
        #expect(StatusIcon.image.size == NSSize(width: 18, height: 18))
        #expect(StatusIcon.image.accessibilityDescription == "Tishka")
    }

    @Test(arguments: [1, 2])
    func twoEyesWithAGlintEachAndNothingElse(scale: Int) throws {
        let alpha = try alpha(scale: scale)
        // Solid where an eye is: the middle of each, a little below the glint.
        #expect(alpha(5, 7.5) > 0.9)
        #expect(alpha(13, 7.5) > 0.9)
        // Clear between the eyes, in the corners and around them: at 18 pt two shapes must stay two.
        for (x, y) in [(9.0, 9.0), (0.5, 0.5), (17.5, 17.5), (0.5, 17.5), (17.5, 0.5), (9.0, 1.0), (9.0, 17.0)] {
            #expect(alpha(x, y) < 0.05, "(\(x), \(y))")
        }
        // The glint is a hole, so the bar shows through in light and in dark.
        #expect(alpha(6.25, 11.25) < 0.5)
        #expect(alpha(14.25, 11.25) < 0.5)
        // The same eye twice, 8 pt apart.
        for y in stride(from: 0.5, to: 18, by: 1) {
            for x in stride(from: 0.5, to: 9, by: 1) { #expect(abs(alpha(x, y) - alpha(x + 8, y)) < 0.02, "(\(x), \(y))") }
        }
    }

    /// For a look at the icon as a light and a dark menu bar tint it, at 1x and 2x, enlarged pixel for pixel:
    ///
    ///     TISHKA_ICON_PNG=.tmp/icon swift test --filter theIconForALook
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_ICON_PNG"] != nil))
    func theIconForALook() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TISHKA_ICON_PNG"] ?? "", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        func bitmap(_ side: Int, _ draw: (NSRect) -> Void) throws -> NSBitmapImageRep {
            let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: side, pixelsHigh: side, bitsPerSample: 8, samplesPerPixel: 4,
                                                       hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
            NSGraphicsContext.current?.imageInterpolation = .none
            draw(NSRect(x: 0, y: 0, width: side, height: side))
            NSGraphicsContext.current?.flushGraphics()
            NSGraphicsContext.restoreGraphicsState()
            return bitmap
        }
        for (bar, paper, ink) in [("light", NSColor(white: 0.93, alpha: 1), NSColor.black), ("dark", NSColor(white: 0.16, alpha: 1), NSColor.white)] {
            for scale in [1, 2] {
                let tinted = try bitmap(18 * scale) { box in
                    StatusIcon.image.draw(in: box)
                    ink.set()
                    box.fill(using: .sourceIn)
                }
                let enlarged = try bitmap(288) { box in
                    paper.set()
                    box.fill()
                    tinted.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: [.interpolation: NSImageInterpolation.none.rawValue])
                }
                try #require(enlarged.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("eyes-\(bar)@\(scale)x.png"))
            }
        }
    }

    @Test func theMenuIsBuiltFromTheStateOfTheMomentItOpens() throws {
        _ = NSApplication.shared
        var state = MenuState()
        state.hooks = .connected
        var chosen: [MenuAction] = []
        let item = StatusItem(state: { state }, perform: { chosen.append($0) }, inMenuBar: false)
        let menu = NSMenu()

        item.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == buildMenu(state).map(\.label))
        let mic = try #require(buildMenu(state).firstIndex { $0.action == .toggleMic })
        let before = menu.items[mic].title, rows = menu.items.count

        state.mic = .muted   // "Mute my mic" becomes "Unmute my mic"
        item.menuNeedsUpdate(menu)
        #expect(menu.items.map(\.title) == buildMenu(state).map(\.label))
        #expect(menu.items[mic].title != before)
        #expect(menu.items.count == rows)   // rebuilt, not appended

        menu.performActionForItem(at: mic)
        #expect(chosen == [.toggleMic])
    }
}
