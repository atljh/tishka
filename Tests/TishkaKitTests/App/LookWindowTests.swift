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

    /// It may stay open for days behind the window the user works in.
    @Test(arguments: [ControlActiveState.key, .active, .inactive]) func theFormsMoveOnlyWhileTheUserIsAtThem(state: ControlActiveState) async throws {
        _ = NSApplication.shared
        let window = NSWindow(contentViewController: NSHostingController(rootView: LookView(settings: SettingsStore(file: nil)).environment(\.controlActiveState, state)))
        window.isReleasedWhenClosed = false
        window.layoutIfNeeded()
        func lights(_ view: NSView) -> [LightNSView] { (view as? LightNSView).map { [$0] } ?? view.subviews.flatMap(lights) }
        let forms = lights(try #require(window.contentView))
        #expect(forms.count == MascotForm.allCases.count)
        #expect(forms.filter { !$0.isResting }.count == (state == .inactive ? 0 : forms.count))
        window.contentViewController = nil
    }

    @Test func theIconHasItsPlateAndItsMargin() throws {
        #expect(Pictures.commands["icon"]?(["--help"]) == 2 && !FileManager.default.fileExists(atPath: "--help"), "a wish for help is no folder")
        let icon = try #require(AppIcon.png(128).flatMap(NSBitmapImageRep.init(data:)))
        #expect(icon.pixelsWide == 128 && icon.pixelsHigh == 128)
        #expect((icon.colorAt(x: 2, y: 2)?.alphaComponent ?? 1) < 0.05, "clear outside the plate")
        #expect((icon.colorAt(x: 64, y: 16)?.alphaComponent ?? 0) > 0.95, "solid on it")
    }
}
#endif
