import AppKit
import SwiftUI
import TishkaCore

/// The commands that draw: each fills a folder with pictures.
enum Pictures {
    static let commands: [String: ([String]) -> Int32] = [
        "icon": command("icon <folder.iconset>", icon),
        "snapshot": command("snapshot <folder>", states),
    ]

    private static func command(_ usage: String, _ fill: @escaping @MainActor (URL) throws -> Void) -> ([String]) -> Int32 {
        { arguments in
            func fail(_ message: String, _ code: Int32) -> Int32 { FileHandle.standardError.write(Data((message + "\n").utf8)); return code }
            guard arguments.count == 1, !arguments[0].hasPrefix("-") else { return fail("usage: tishka \(usage)", 2) }   // --help is no folder
            let folder = URL(fileURLWithPath: arguments[0], isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try MainActor.assumeIsolated { try fill(folder) }
                return 0
            } catch { return fail(error.localizedDescription, 1) }
        }
    }

    /// The app's icon, for `iconutil`.
    @MainActor private static func icon(_ folder: URL) throws {
        for points in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                try AppIcon.png(points * scale)?.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
            }
        }
    }

    /// The island in every state it can be in and on every kind of display, with the look the settings ask for: what a change
    /// of its looks is judged by.
    @MainActor private static func states(_ folder: URL) throws {
        var options = IslandRenderer.Options()
        options.settings = SettingsStore().value
        for fixture in IslandFixtures.all() {
            options.now = IslandFixtures.now; options.level = fixture.level; options.hoveredTile = fixture.hoveredTile
            for layout in IslandMetrics.Layout.allCases {
                try IslandRenderer.png(fixture.snapshot, layout, scale: 2, backdrop: true, options: options)?
                    .write(to: folder.appendingPathComponent("\(fixture.name)\(layout == .notch ? "" : "-\(layout)").png"))
            }
        }
    }
}

/// The app's icon, drawn by the code that draws him: at work, in the look he has until the user picks one.
enum AppIcon {
    @MainActor static func png(_ pixels: Int) -> Data? {
        // Apple's grid for a 1024 icon: a plate of 824 with corners of 185, and the shadow in the margin.
        let unit = Double(pixels) / 1024, plate = 824 * unit, art = 700 * unit
        let shape = RoundedRectangle(cornerRadius: 185 * unit, style: .continuous)
        let renderer = ImageRenderer(content: ZStack {
            shape.fill(LinearGradient(colors: [RGBA(hex: 0x15234E).color, RGBA(hex: 0x05070F).color], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.35), radius: 14 * unit, y: 10 * unit)
            LightView(picture: MovingPicture { Mascot.draw(MascotFrame(time: 2.35, mood: .working, moodStart: -30, stirred: 2), size: $1) },
                      key: 0, bleed: 0.2, at: .now)
                .frame(width: art, height: art)
                .frame(width: plate, height: plate)
                .clipShape(shape)
            shape.strokeBorder(.white.opacity(0.09), lineWidth: max(2 * unit, 0.5))
        }
        .frame(width: plate, height: plate)
        .frame(width: Double(pixels), height: Double(pixels)))
        renderer.scale = 1
        return renderer.cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}
