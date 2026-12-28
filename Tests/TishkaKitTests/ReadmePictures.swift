#if os(macOS)
import AppKit
import SwiftUI
import Testing
@testable import TishkaCore
@testable import TishkaKit

/// The README's moving pictures, made by the app's own code and run by `scripts/pictures.sh`; an ordinary test run skips
/// them. Each fills the folder it is given with numbered frames. `TISHKA_LANG=ru`: in Russian.
@MainActor @Suite(.serialized) struct ReadmePictures {
    nonisolated static let env = ProcessInfo.processInfo.environment

    init() { _ = NSApplication.shared }

    private func speaking<T>(_ body: @MainActor () async throws -> T) async rethrows -> T {
        if Self.env["TISHKA_LANG"] == "ru" { L10n.language = .ru }
        defer { L10n.language = .en }
        return try await body()
    }

    private func keep(_ picture: NSBitmapImageRep, _ name: String, in folder: String) throws {
        try #require(picture.representation(using: .png, properties: [:])).write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
    }

    /// The island through a quarter of a minute of somebody's day, moving as it really does: played by the clock in a
    /// clear window that nobody sees. `frames.txt` says how long each frame stood, in the words of `img2webp`.
    @Test(.enabled(if: env["TISHKA_STORY"] != nil)) func story() async throws {
        try await speaking {
            let folder = Self.env["TISHKA_STORY"]!, length = 14.5, size = CGSize(width: 1000, height: 320)
            let metrics = IslandRenderer.metrics(.notch), island = Island(stateFile: nil)
            var ctx = IslandContext(metrics: metrics)
            ctx.island = island
            ctx.now = Date()
            let model = IslandModel(snapshot: island.snapshot, ctx: ctx)
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.ignoresMouseEvents = true
            let host = NSHostingView(rootView: ZStack(alignment: .top) {
                ScreenBackdrop(metrics: metrics)
                IslandStage(model: model).padding(.top, -IslandMetrics.overhang)
            }.frame(width: size.width, height: size.height, alignment: .top).clipped())
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }

            enum Session: String { case chat, basket, notes }
            @MainActor func post(_ session: Session, _ mood: Mood, _ text: String? = nil) {
                let (name, project) = switch session {
                case .chat: (tr("Rate-limit the chat", "Лимит запросов в чате"), "api")
                case .basket: (tr("Checkout rounding errors", "Округление в корзине"), "shop")
                case .notes: (tr("Release notes", "Заметки к релизу"), "docs")
                }
                island.post(IslandEvent(session: session.rawValue, mood: mood, text: text, project: project, name: name))
            }
            var story: [(at: Double, happens: @MainActor () -> Void)] = [
                (0, { post(.chat, .working, tr("editing limiter.ts", "правит limiter.ts"))
                      post(.basket, .working, tr("running npm test", "запуск npm test"))
                      post(.notes, .working, tr("reading CHANGELOG.md", "читает CHANGELOG.md")) }),
                (1.8, { post(.notes, .done) }),
                (4.8, { island.handle(.hover(true)) }),
                (7.8, { island.handle(.hover(false)) }),
                (9.2, { post(.basket, .needsYou, tr("Needs your OK: deploying to staging", "Нужно ваше OK: выкладка на стейджинг")) }),
                (12.8, { post(.basket, .working, tr("deploying to staging", "выкладывает на стейджинг")) }),
            ]
            let began = Date()
            var frames: [(at: Double, picture: NSBitmapImageRep)] = []
            while case let now = Date().timeIntervalSince(began), now < length {
                while let next = story.first, next.at <= now { next.happens(); story.removeFirst() }
                island.tick()
                if island.snapshot != model.snapshot {
                    withAnimation(.island) { model.snapshot = island.snapshot; model.place = IslandLayout.place(island.snapshot, ctx: model.ctx, current: model.place.rect) }
                }
                model.ctx.now = Date()
                try await Task.sleep(for: .milliseconds(4))   // SwiftUI takes its turn
                let picture = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                picture.size = size
                host.cacheDisplay(in: host.bounds, to: picture)
                frames.append((Date().timeIntervalSince(began), picture))
                try await Task.sleep(for: .seconds(max(0, Double(frames.count) / 25 - Date().timeIntervalSince(began))))
            }
            let ends = frames.dropFirst().map(\.at) + [length]
            var list = ""
            for (index, (frame, end)) in zip(frames, ends).enumerated() {
                let name = String(format: "%05d.png", index)
                try keep(frame.picture, name, in: folder)
                list += "-d \(max(1, Int(((end - frame.at) * 1000).rounded()))) \(name)\n"
            }
            try list.write(toFile: folder + "/frames.txt", atomically: true, encoding: .utf8)
        }
    }

    /// What he looks like at four things he does: stills of one size, for the table at the top of the README.
    @Test(.enabled(if: env["TISHKA_CARDS"] != nil)) func cards() async throws {
        try await speaking {
            let size = CGSize(width: 520, height: 216), metrics = IslandRenderer.metrics(.notch)
            for (name, state) in [("works", "work-chat"), ("asks", "confirm"), ("talks", "chat-replying"), ("watches", "question")] {
                var options = IslandRenderer.Options()
                options.now = IslandFixtures.now
                var snapshot = try #require(IslandFixtures.named(state)).snapshot
                if name == "talks" {   // something the chat does know: the sessions, and not the calendar
                    snapshot.chat?.heard = tr("what is api up to?", "чем занят api?")
                    snapshot.chat?.reply = tr("Claude Code is working there. The last thing it did was editing limiter.ts, two minutes ago.",
                                              "Там работает Claude Code. Последнее, что он делал, — правил limiter.ts, две минуты назад.")
                }
                let island = try #require(IslandRenderer.image(snapshot, .notch, scale: 2, backdrop: false, options: options))
                let renderer = ImageRenderer(content: ZStack(alignment: .top) {
                    ScreenBackdrop(metrics: metrics).frame(width: 1100, height: size.height)   // the menus stay outside the picture
                    Image(decorative: island, scale: 2)
                }.frame(width: size.width, height: size.height, alignment: .top).clipped())
                renderer.scale = 2
                try keep(NSBitmapImageRep(cgImage: #require(renderer.cgImage)), name + ".png", in: Self.env["TISHKA_CARDS"]!)
            }
        }
    }

    /// The band at the top of the README: he at work, and his other looks going back into the dark on either side.
    /// No words, so one picture serves every language; clear corners, so it sits on a light page and a dark one.
    @Test(.enabled(if: env["TISHKA_BANNER"] != nil)) func banner() throws {
        let renderer = ImageRenderer(content: Banner())
        renderer.scale = 2
        try keep(NSBitmapImageRep(cgImage: #require(renderer.cgImage)), "banner.png", in: Self.env["TISHKA_BANNER"]!)
    }

    private struct Banner: View {
        var body: some View {
            HStack(spacing: 34) {
                light(.horizon, 50, 0.4); light(.wave, 68, 0.65); light(.aurora, 84, 0.9)
                light(.whirl, 150, 1).padding(.horizontal, 14)
                light(.pulse, 84, 0.9); light(.ember, 68, 0.65); light(.gaze, 50, 0.4)
            }
            .frame(width: 960, height: 210)
            .background(RadialGradient(colors: [Color(red: 0.05, green: 0.10, blue: 0.24), .black], center: .center, startRadius: 0, endRadius: 400))
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }

        private func light(_ form: MascotForm, _ height: Double, _ opacity: Double) -> some View {
            LightView(picture: MovingPicture { _, height in Mascot.draw(MascotReel.frame(at: MascotReel.seconds + 6, look: MascotLook(form: form)), size: height) },
                      key: 0, at: .now)
                .frame(width: height * form.aspect, height: height)
                .opacity(opacity)
        }
    }

    /// The looks side by side through one round of `MascotReel`, 20 frames a second. No words, so one picture serves every language.
    @Test(.enabled(if: env["TISHKA_LOOKS"] != nil)) func looks() throws {
        for index in 0..<Int(MascotReel.seconds * 20) {
            // The second round: the first one has no past to change from, and the picture must join end to start.
            let renderer = ImageRenderer(content: Looks(time: MascotReel.seconds + Double(index) / 20))
            renderer.scale = 1.5
            try keep(NSBitmapImageRep(cgImage: #require(renderer.cgImage)), String(format: "%05d.png", index), in: Self.env["TISHKA_LOOKS"]!)
        }
    }

    private struct Looks: View {
        var time: Double

        var body: some View {
            VStack(spacing: 22) {
                ForEach(LookView.rows, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(row, id: \.self) { form in
                            LightView(picture: MovingPicture { _, height in Mascot.draw(MascotReel.frame(at: time, look: MascotLook(form: form)), size: height) },
                                      key: time, at: .now)
                                .frame(width: 128 * form.aspect, height: 128)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(.vertical, 22)
            .frame(width: 840)
            .background(.black)
        }
    }
}
#endif
