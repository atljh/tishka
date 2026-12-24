import AppKit
import SwiftUI
import TishkaCore

/// The app's icon, drawn by the code that draws him: `tishka icon <folder>.iconset`, then `iconutil`.
enum AppIcon {
    static func run(_ arguments: [String]) -> Int32 {
        guard arguments.count == 1 else {
            FileHandle.standardError.write(Data("usage: tishka icon <folder.iconset>\n".utf8))
            return 2
        }
        let folder = URL(fileURLWithPath: arguments[0], isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for points in [16, 32, 128, 256, 512] {
                for scale in [1, 2] {
                    guard let data = MainActor.assumeIsolated({ png(points * scale) }) else { return 1 }
                    try data.write(to: folder.appendingPathComponent("icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"))
                }
            }
            return 0
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    @MainActor static func png(_ pixels: Int, look: MascotLook = MascotLook()) -> Data? {
        // Apple's grid for a 1024 icon: a plate of 824 with corners of 185, and the shadow in the margin.
        let unit = Double(pixels) / 1024, plate = 824 * unit, art = 700 * unit
        let gradient = Mascot.iconGradient(for: look.form)
        let shape = RoundedRectangle(cornerRadius: 185 * unit, style: .continuous)
        let renderer = ImageRenderer(content: ZStack {
            shape.fill(LinearGradient(colors: [gradient.top.color, gradient.bottom.color], startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.35), radius: 14 * unit, y: 10 * unit)
            LightView(picture: MovingPicture { Mascot.icon(size: $1, look: look) }, key: look, bleed: 0.2, at: .now)
                .frame(width: art * look.form.aspect, height: art)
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
