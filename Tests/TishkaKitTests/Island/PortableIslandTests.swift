import AppKit
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// Letters by AppKit, to look at the portable island without the system it is for.
@MainActor final class AppKitLetters: IslandLetters {
    private func text(_ text: String, _ font: IslandFont, scale: Double, lines: Int) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        let weight: NSFont.Weight = switch font.weight { case .regular: .regular; case .medium: .medium; case .semibold: .semibold }
        return NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: font.size * scale, weight: weight), .paragraphStyle: style,
                                                             .foregroundColor: NSColor.white])
    }

    func size(of text: String, _ font: IslandFont, width: Double, lines: Int) -> CGSize {
        let line = self.text("Ag", font, scale: 1, lines: 1).size().height.rounded(.up)
        let box = self.text(text, font, scale: 1, lines: lines).boundingRect(with: CGSize(width: lines == 1 ? 10_000 : width, height: 10_000), options: [.usesLineFragmentOrigin])
        return CGSize(width: min(box.width.rounded(.up), width), height: min(box.height.rounded(.up), line * Double(lines)))
    }

    func mask(of text: String, _ font: IslandFont, width: Int, height: Int, scale: Double, lines: Int) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue), let data = context.data else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        self.text(text, font, scale: scale, lines: lines).draw(with: CGRect(x: 0, y: 0, width: width, height: height),
                                                               options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        NSGraphicsContext.restoreGraphicsState()
        return Array(UnsafeRawBufferPointer(start: data, count: width * height))
    }
}

@MainActor struct PortableIslandTests {
    /// Every state a coding session can bring about, as PNG: `TISHKA_PORTABLE=<dir> swift test --filter PortableIsland`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_PORTABLE"] != nil)) func pictures() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["TISHKA_PORTABLE"]!)
        let painter = IslandPainter(letters: AppKitLetters())
        for fixture in IslandFixtures.all(.en) where ["rest", "message", "asleep", "question-folded", "question", "question-long", "tiles-1", "tiles-4", "tiles-8", "tiles-empty", "question-tiles", "long-line"].contains(fixture.name) {
            for (form, accent) in [(MascotForm.whirl, ""), (.gaze, "")] {
                let picture = IslandPicture(fixture.snapshot, aspect: form.aspect, pointer: fixture.hoveredTile.map { .tile($0) }, letters: AppKitLetters())
                let frame = MascotFrame(time: 1003.4, mood: fixture.snapshot.mood, moodStart: 1000, stirred: 1002, look: MascotLook(form: form, accent: AccentPreset.color(accent)))
                let made = painter.frame(picture, size: picture.size, mascot: Mascot.draw(frame, size: Double(picture.face.height)), face: picture.face, scale: 2)
                try png(made, to: folder.appendingPathComponent("\(fixture.name)-\(form.rawValue).png"))
            }
        }
    }

    private func png(_ frame: (width: Int, height: Int, pixels: [UInt32]), to url: URL) throws {
        var pixels = frame.pixels
        let context = try #require(CGContext(data: &pixels, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: frame.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        let image = try #require(context.makeImage())
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: url)
    }
}
