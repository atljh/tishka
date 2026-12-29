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
                (5.6, { island.handle(.openTile(SessionID.others)) }),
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

    /// What he looks like at six things he does: stills of one size, for the table at the top of the README.
    @Test(.enabled(if: env["TISHKA_CARDS"] != nil)) func cards() async throws {
        try await speaking {
            let size = CGSize(width: 520, height: 216), metrics = IslandRenderer.metrics(.notch)
            for (name, state) in [("works", "work-chat"), ("asks", "confirm"), ("talks", "chat-replying"), ("watches", "question"),
                                  ("shows", "rest"), ("instant", "chat-replying")] {
                var options = IslandRenderer.Options()
                options.now = IslandFixtures.now
                var snapshot = try #require(IslandFixtures.named(state)).snapshot
                if name == "talks" {   // something the chat does know: the sessions, and not the calendar
                    snapshot.chat?.heard = tr("what is api up to?", "чем занят api?")
                    snapshot.chat?.reply = tr("Claude Code is working there. The last thing it did was editing limiter.ts, two minutes ago.",
                                              "Там работает Claude Code. Последнее, что он делал, — правил limiter.ts, две минуты назад.")
                }
                if name == "instant" {   // a plain command that went well: the reply says it all (`HandsEngine.instantly`), and he rests again
                    snapshot.mood = .idle
                    snapshot.chat?.heard = tr("open Notes, press Command N and type milk", "открой Заметки, нажми Command N и напечатай молоко")
                    snapshot.chat?.reply = tr("Done.", "Готово.")
                    snapshot.chat?.replying = false
                }
                let island = try #require(IslandRenderer.image(snapshot, .notch, scale: 2, backdrop: false, options: options))
                let shown = name == "shows" ? try Shown(size: size) : nil
                let renderer = ImageRenderer(content: ZStack(alignment: .top) {
                    ScreenBackdrop(metrics: metrics).frame(width: 1100, height: size.height)   // the menus stay outside the picture
                    shown
                    if name == "instant" { Note() }
                    Image(decorative: island, scale: 2)
                }.frame(width: size.width, height: size.height, alignment: .top).clipped())
                renderer.scale = 2
                try keep(NSBitmapImageRep(cgImage: #require(renderer.cgImage)), name + ".png", in: Self.env["TISHKA_CARDS"]!)
            }
        }
    }

    /// The band at the top of the README: he at work, and his other looks going back into the dark on either side, 20 frames
    /// a second. No words, so one picture serves every language; clear corners, so it sits on a light page and a dark one.
    @Test(.enabled(if: env["TISHKA_BANNER"] != nil)) func banner() throws {
        let length = 6.0, fade = 1.0
        for index in 0..<Int(length * 20) {
            // The end goes over into what came before the start, so that the round has no seam.
            let time = Double(index) / 20, over = max(0, (time - (length - fade)) / fade)
            let renderer = ImageRenderer(content: ZStack {
                Banner(time: time)
                if over > 0 { Banner(time: time - length).compositingGroup().opacity(over * over * (3 - 2 * over)) }
            }.clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous)))
            renderer.scale = 1.5
            try keep(NSBitmapImageRep(cgImage: #require(renderer.cgImage)), String(format: "%05d.png", index), in: Self.env["TISHKA_BANNER"]!)
        }
    }

    private struct Banner: View {
        var time: Double

        var body: some View {
            HStack(spacing: 34) {
                light(.horizon, 54, 0.75); light(.wave, 70, 0.85); light(.aurora, 84, 0.95)
                light(.whirl, 150, 1).padding(.horizontal, 14)
                light(.pulse, 84, 0.95); light(.ember, 70, 0.85); light(.gaze, 54, 0.75)
            }
            .frame(width: 960, height: 210)
            .background(RadialGradient(colors: [Color(red: 0.05, green: 0.10, blue: 0.24), .black], center: .center, startRadius: 0, endRadius: 400))
        }

        private func light(_ form: MascotForm, _ height: Double, _ opacity: Double) -> some View {
            var trail = MascotTrail(mood: .working, at: 0)   // something happens every now and then, or he would come to rest
            for stir in stride(from: 50, through: 60 + time, by: 1.3) { trail.note(mood: .working, since: -3600, stirred: stir) }
            let frame = trail.frame(at: 60 + time, lively: true, look: MascotLook(form: form))
            return LightView(picture: MovingPicture { _, height in Mascot.draw(frame, size: height) }, key: time, at: .now)
                .frame(width: height * form.aspect, height: height)
                .opacity(opacity)
        }
    }

    /// A window of no app in particular: what he does is done in one.
    private struct Pane<Content: View>: View {
        var title: String
        @ViewBuilder var content: Content

        var body: some View {
            VStack(spacing: 0) {
                HStack(spacing: 7) {
                    ForEach([0xFF5F57, 0xFEBC2E, 0x28C840] as [UInt32], id: \.self) { Circle().fill(RGBA(hex: $0).color).frame(width: 11, height: 11) }
                    Text(verbatim: title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.black.opacity(0.8)).padding(.leading, 8)
                    Spacer()
                }
                .padding(.horizontal, 13)
                .frame(height: 36)
                content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white).shadow(color: .black.opacity(0.28), radius: 14, y: 6))
        }
    }

    /// The note a plain command has just made and written in.
    private struct Note: View {
        var body: some View {
            Pane(title: tr("Notes", "Заметки")) {
                HStack(spacing: 1) {
                    Text(verbatim: tr("milk", "молоко")).font(.system(size: 20, weight: .bold)).foregroundStyle(.black.opacity(0.85))
                    Rectangle().fill(RGBA(hex: 0xE0A100).color).frame(width: 2, height: 22)
                }
                .padding(.leading, 24).padding(.top, 88)
            }
            .frame(width: 480, height: 240)
            .offset(y: 46)
        }
    }

    /// "Where do I make the text on the screen larger?" The ring, the drop and the bubble are where the app would put them,
    /// in its own colours and lines, round a setting as macOS names it.
    private struct Shown: View {
        var size: CGSize
        var drop: NSBitmapImageRep

        init(size: CGSize) throws {
            self.size = size
            let view = try #require(DropCursor().drop.contentView)
            drop = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 60, pixelsHigh: 60, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                 isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            drop.size = DropGeometry.size
            view.cacheDisplay(in: view.bounds, to: drop)
        }

        var body: some View {
            let display = CGRect(origin: .zero, size: size), step = 88.0, option = CGSize(width: 74, height: 50)
            let first = CGRect(x: 41, y: 90, width: option.width + 10, height: option.height + (L10n.language == .ru ? 34 : 20))
            let ring = RingGeometry.ring(around: first, on: display), tip = RingGeometry.tip(at: ring, on: display)
            let words = tr("Press “Larger Text”", "Нажмите «Более крупный текст»")
            let bubble = DropGeometry.bubbleSize(text: (words as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]))
            let at = CGRect(origin: DropGeometry.origin(tipAt: tip, screenHeight: size.height), size: DropGeometry.size)
            let beside = RingGeometry.bubble(bubble, ring: RingGeometry.flip(ring, screenHeight: size.height), drop: at, visible: display)
            let around = ring.insetBy(dx: -RingGeometry.margin, dy: -RingGeometry.margin)
            // The path is AppKit's, from the bottom up.
            let line = Path(RingGeometry.path(in: around.size)).applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: around.minX, ty: around.maxY))
            ZStack(alignment: .topLeading) {
                Pane(title: tr("Displays", "Мониторы")) { Color.clear }.frame(width: 480, height: 240).offset(x: 20, y: 46)
                ForEach(0..<5) { index in
                    let letters = 25.0 - 4 * Double(index)
                    VStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LinearGradient(colors: [RGBA(hex: 0x86AEF5).color, RGBA(hex: 0xB9A2EC).color], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .overlay(Text(verbatim: "Aa").font(.system(size: letters, weight: .semibold)).foregroundStyle(.white))
                            .frame(width: option.width, height: option.height)
                        Text(verbatim: index == 0 ? tr("Larger Text", "Более крупный текст") : index == 4 ? tr("More Space", "Больше места") : "")
                            .font(.system(size: 11)).foregroundStyle(.black.opacity(0.6)).multilineTextAlignment(.center)
                            .frame(width: option.width + 10, alignment: .top)
                    }
                    .frame(width: step)
                    .offset(x: first.midX - step / 2 + Double(index) * step, y: first.minY)
                }
                line.stroke(.white, lineWidth: RingGeometry.width + 2).shadow(color: .black.opacity(0.4), radius: 4, y: 1)
                line.stroke(Color(nsColor: DropGeometry.blue), lineWidth: RingGeometry.width)
                Text(verbatim: words).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                    .frame(width: bubble.width, height: bubble.height)
                    .background(.black.opacity(0.88), in: RoundedRectangle(cornerRadius: 13))
                    .offset(x: beside.x, y: size.height - beside.y - bubble.height)
                Image(nsImage: { let image = NSImage(size: DropGeometry.size); image.addRepresentation(drop); return image }())
                    .offset(x: at.minX, y: size.height - at.maxY)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    /// The looks side by side through one round of `MascotReel`, 15 frames a second. No words, so one picture serves every language.
    @Test(.enabled(if: env["TISHKA_LOOKS"] != nil)) func looks() throws {
        for index in 0..<Int(MascotReel.seconds * 15) {
            // The second round: the first one has no past to change from, and the picture must join end to start.
            let renderer = ImageRenderer(content: Looks(time: MascotReel.seconds + Double(index) / 15))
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
