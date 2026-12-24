import AppKit
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

/// Looking at the island without a screen: every fixture, both layouts, both languages, as PNG files.
///
///     TISHKA_RENDER=/some/dir swift test --filter RenderTests
///
/// writes `<dir>/<language>/<layout>/<fixture>.png` (the island on the top of a screen, 2x) and
/// contact sheets `<dir>/sheet-<language>-<layout>-<n>.png`. `TISHKA_RENDER_ONLY=a,b` keeps it to
/// fixtures whose names contain one of those; `TISHKA_RENDER_SCALE=1` draws for a 1x display;
/// `TISHKA_RENDER_FORM=gaze` draws another form of his; `TISHKA_RENDER_CONTRAST=1` draws with Increase Contrast.
private let renderDirectory = ProcessInfo.processInfo.environment["TISHKA_RENDER"].map { URL(fileURLWithPath: $0, isDirectory: true) }

@MainActor @Suite(.serialized) struct RenderTests {
    @Test(.enabled(if: renderDirectory != nil)) func everyFixtureInBothLayouts() throws {
        let directory = try #require(renderDirectory)
        let environment = ProcessInfo.processInfo.environment
        let only = environment["TISHKA_RENDER_ONLY"]?.split(separator: ",").map(String.init)
        let scale = environment["TISHKA_RENDER_SCALE"].flatMap(Double.init) ?? 2
        let saved = L10n.language
        defer { L10n.language = saved }

        for language in Language.allCases {
            L10n.language = language
            let fixtures = IslandFixtures.all(language).filter { fixture in only?.contains { fixture.name.contains($0) } ?? true }
            for notch in [true, false] {
                let layout = notch ? "notch" : "capsule"
                let folder = directory.appendingPathComponent(language.rawValue).appendingPathComponent(layout)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var shots: [(name: String, image: CGImage)] = []
                for fixture in fixtures {
                    var options = IslandRenderer.Options()
                    options.now = IslandFixtures.now
                    options.level = fixture.level
                    options.hoveredTile = fixture.hoveredTile
                    options.strongContrast = environment["TISHKA_RENDER_CONTRAST"] != nil
                    options.settings.form = environment["TISHKA_RENDER_FORM"] ?? options.settings.form
                    let image = try #require(IslandRenderer.image(fixture.snapshot, notch: notch, scale: scale, backdrop: true, options: options))
                    try png(image).write(to: folder.appendingPathComponent("\(fixture.name).png"))
                    shots.append((fixture.name, image))
                }
                // Sheets of a few shots each, small enough to be read at full size.
                var sheet: [(name: String, image: CGImage)] = [], height = 0, number = 1
                func flush() throws {
                    guard !sheet.isEmpty else { return }
                    let view = VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(sheet.enumerated()), id: \.offset) { _, shot in
                            Text(verbatim: "\(shot.name) · \(layout) · \(language.rawValue)")
                                .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).padding(8)
                            Image(decorative: shot.image, scale: 1)
                        }
                    }.background(Color(white: 0.25))
                    let renderer = ImageRenderer(content: view)
                    renderer.scale = 1
                    try png(try #require(renderer.cgImage)).write(to: directory.appendingPathComponent("sheet-\(language.rawValue)-\(layout)-\(number).png"))
                    sheet = []; height = 0; number += 1
                }
                for shot in shots {
                    if height + shot.image.height > 1500 { try flush() }
                    sheet.append(shot); height += shot.image.height + 44
                }
                try flush()
            }
        }
    }

    private func png(_ image: CGImage) throws -> Data {
        try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
    }
}
