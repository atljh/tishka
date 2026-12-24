import AppKit
import TishkaCore

enum StatusIcon {
    /// Tishka's eyes at menu bar size: two tall eyes, each with a glint. A template image, so macOS
    /// tints it for a light bar, a dark one and a highlighted one, and the glints are holes the bar shows through.
    @MainActor static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            let eyes = NSBezierPath()
            eyes.windingRule = .evenOdd   // what is drawn twice is cut out
            for x in [5.0, 13.0] {
                eyes.appendOval(in: NSRect(x: x - 3, y: 4, width: 6, height: 10))
                eyes.appendOval(in: NSRect(x: x, y: 10, width: 2, height: 2))   // on whole points: two crisp pixels at 1x
            }
            NSColor.black.setFill()
            eyes.fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = AppInfo.name
        return image
    }()
}
