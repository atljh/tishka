#if os(macOS)
import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// The Appearance window, never put on screen. `TISHKA_LOOK_PNG=<file>` keeps a picture of it, to look at.
@MainActor @Suite struct LookWindowTests {
    @Test func showsEveryFormAndFitsItsWindow() throws {
        _ = NSApplication.shared
        let settings = SettingsStore(file: nil)
        settings.update { $0.form = "wave"; $0.accent = "crimson" }
        let env = ProcessInfo.processInfo.environment
        let window = NSWindow(contentViewController: NSHostingController(rootView: LookView(settings: settings, at: env["TISHKA_LOOK_TIME"].flatMap(Double.init) ?? 6)))
        window.appearance = NSAppearance(named: .darkAqua)
        window.layoutIfNeeded()
        let view = try #require(window.contentView)
        #expect(view.fittingSize.width > 600 && view.fittingSize.width < 760, "the balls of light in one row, and no wider: \(view.fittingSize)")
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        if let file = env["TISHKA_LOOK_PNG"] { try picture.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: file)) }
    }

    @Test func theIconHasItsPlateAndItsMargin() throws {
        let icon = try #require(AppIcon.png(128).flatMap(NSBitmapImageRep.init(data:)))
        #expect(icon.pixelsWide == 128 && icon.pixelsHigh == 128)
        #expect((icon.colorAt(x: 2, y: 2)?.alphaComponent ?? 1) < 0.05, "clear outside the plate")
        #expect((icon.colorAt(x: 64, y: 16)?.alphaComponent ?? 0) > 0.95, "solid on it")
    }
}
#endif
