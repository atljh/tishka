#if os(macOS)
import Testing
import SwiftUI
import ImageIO
import UniformTypeIdentifiers
import TishkaCore
@testable import TishkaKit

// Throwaway: a quick look at one form while the real render harness is being written.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_PEEK"] != nil)) @MainActor func peek() throws {
    let env = ProcessInfo.processInfo.environment
    let form = MascotForm(rawValue: env["TISHKA_FORM"] ?? "whirl") ?? .whirl
    let look = MascotLook(form: form, accent: AccentPreset.color(env["TISHKA_ACCENT"] ?? ""))
    let times: [Double] = env["TISHKA_TIMES"].map { $0.split(separator: ",").compactMap { Double($0) } } ?? [0.1, 0.3, 0.6, 1.0, 1.5, 2.2, 4.0, 30]
    let moods: [Mood] = env["TISHKA_MOODS"].map { $0.split(separator: ",").compactMap { Mood(rawValue: String($0)) } } ?? Mood.allCases
    // TISHKA_QUIET=<seconds since the last stir>: by default something has just happened (the mood has just begun).
    let quiet = env["TISHKA_QUIET"].flatMap(Double.init)
    let from: [Mood: Mood] = [.idle: .done, .listening: .idle, .working: .listening, .needsYou: .working, .done: .working, .failed: .working, .sleep: .idle, .dance: .idle]
    func frame(_ mood: Mood, _ dt: Double) -> MascotFrame {
        let start = 1000.0, prev = from[mood] ?? .idle
        return MascotFrame(time: start + dt, mood: mood, moodStart: start, previous: prev, stirred: quiet.map { start + dt - $0 },
                           reducedMotion: env["TISHKA_REDUCED"] != nil, lively: env["TISHKA_LIVELY"] != nil, look: look,
                           before: [MoodSpan(mood: prev, start: start - 4, stirred: start - 0.5)])
    }
    let box = Double(env["TISHKA_BOX"] ?? "") ?? 96
    let style: MascotStyle = env["TISHKA_STYLE"] == "face" ? .face : env["TISHKA_STYLE"] == "full" ? .full : box >= 48 ? .full : .face
    let sheet = VStack(alignment: .leading, spacing: 4) {
        ForEach(moods, id: \.self) { mood in
            HStack(spacing: 4) {
                Text(mood.rawValue).font(.system(size: 11)).foregroundStyle(.gray).frame(width: 64, alignment: .leading)
                ForEach(Array(times.enumerated()), id: \.offset) { _, dt in
                    Canvas { ctx, _ in ctx.draw(Mascot.draw(frame(mood, dt), style: style, size: box)) }.frame(width: box * form.aspect, height: box)
                }
            }
        }
    }.padding(10).background(.black)
    let renderer = ImageRenderer(content: sheet)
    renderer.scale = Double(env["TISHKA_SCALE"] ?? "") ?? 2
    let url = URL(fileURLWithPath: env["TISHKA_PEEK"]!)
    let image = try #require(renderer.cgImage)
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, nil)
    #expect(CGImageDestinationFinalize(dest))
}
#endif

#if os(macOS)
// Throwaway: an animated tour of one form, as the island would drive it.
@Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_PEEK_GIF"] != nil)) @MainActor func peekTour() throws {
    let env = ProcessInfo.processInfo.environment
    let form = MascotForm(rawValue: env["TISHKA_FORM"] ?? "whirl") ?? .whirl
    let look = MascotLook(form: form, accent: AccentPreset.color(env["TISHKA_ACCENT"] ?? ""))
    let dir = URL(fileURLWithPath: env["TISHKA_PEEK_GIF"]!, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    struct Beat { let mood: Mood; let seconds: Double; var stir: Double? = nil; let label: String; let status: String; let color: Color }
    let cyan = Color(red: 0.39, green: 0.82, blue: 1), orange = Color(red: 1, green: 0.62, blue: 0.04), yellow = Color(red: 1, green: 0.84, blue: 0.04)
    let green = Color(red: 0.19, green: 0.82, blue: 0.35), red = Color(red: 1, green: 0.27, blue: 0.23), pink = Color(red: 1, green: 0.22, blue: 0.37)
    let beats: [Beat] = [
        Beat(mood: .idle, seconds: 2.0, label: "покой", status: "", color: .gray),
        Beat(mood: .listening, seconds: 2.2, label: "слушает", status: "Listening", color: orange),
        Beat(mood: .working, seconds: 5.0, stir: 1.2, label: "работает", status: "Working · api", color: cyan),
        Beat(mood: .needsYou, seconds: 4.2, label: "нужен ты", status: "Needs you · api", color: yellow),
        Beat(mood: .done, seconds: 2.6, label: "готово", status: "Done · api", color: green),
        Beat(mood: .idle, seconds: 1.6, label: "покой", status: "", color: .gray),
        Beat(mood: .working, seconds: 2.0, stir: 1.0, label: "работает", status: "Working · web", color: cyan),
        Beat(mood: .failed, seconds: 2.8, label: "ошибка", status: "Failed · web", color: red),
        Beat(mood: .idle, seconds: 1.4, label: "покой", status: "", color: .gray),
        Beat(mood: .dance, seconds: 4.0, label: "танец", status: "Dance break", color: pink),
        Beat(mood: .sleep, seconds: 3.0, label: "сон", status: "Asleep", color: .gray),
    ]
    let t0 = 1000.0, step = 0.03
    var starts: [Double] = [], clock = t0
    for beat in beats { starts.append(clock); clock += beat.seconds }
    func lastStir(_ i: Int, upTo time: Double) -> Double {
        guard let every = beats[i].stir else { return starts[i] }
        return starts[i] + ((min(time, starts[i] + beats[i].seconds - 0.001) - starts[i]) / every).rounded(.down) * every
    }
    func frame(at time: Double) -> (MascotFrame, Beat) {
        let i = starts.lastIndex { $0 <= time } ?? 0
        if i == 0 { return (MascotFrame(time: time, mood: .idle, moodStart: t0 - 60, look: look), beats[0]) }
        let before = (max(0, i - 4)..<i).map { j in MoodSpan(mood: beats[j].mood, start: j == 0 ? t0 - 60 : starts[j], stirred: j == 0 ? t0 - 60 : lastStir(j, upTo: .infinity)) }
        return (MascotFrame(time: time, mood: beats[i].mood, moodStart: starts[i], previous: beats[i - 1].mood, stirred: lastStir(i, upTo: time), look: look, before: before), beats[i])
    }
    func gif(_ name: String, scale: Double, _ view: (MascotFrame, Beat) -> some View) throws {
        let count = Int(((clock - t0) / step).rounded(.down))
        let url = dir.appendingPathComponent(name)
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil))
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for n in 0..<count {
            let (f, beat) = frame(at: t0 + Double(n) * step)
            let renderer = ImageRenderer(content: view(f, beat))
            renderer.scale = scale
            let image = try #require(renderer.cgImage)
            CGImageDestinationAddImage(dest, image, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: step, kCGImagePropertyGIFUnclampedDelayTime: step]] as CFDictionary)
        }
        #expect(CGImageDestinationFinalize(dest))
    }
    try gif("\(form.rawValue)-tour.gif", scale: 1.5) { f, beat in
        VStack(spacing: 2) {
            Canvas { ctx, _ in ctx.draw(Mascot.draw(f, style: .full, size: 128)) }.frame(width: 128 * form.aspect, height: 128)
            Text(beat.label).font(.system(size: 13, weight: .medium)).foregroundStyle(Color(white: 0.6)).frame(height: 18)
        }.frame(width: 128 * form.aspect + 32, height: 172).background(.black)
    }
    try gif("\(form.rawValue)-island.gif", scale: 2) { f, beat in
        HStack(spacing: 8) {
            Canvas { ctx, _ in ctx.draw(Mascot.draw(f, style: .face, size: 22)) }.frame(width: 22 * form.aspect, height: 22)
            Text(beat.status).font(.system(size: 12, weight: .medium)).foregroundStyle(beat.color)
            Spacer(minLength: 0)
        }.padding(.horizontal, 10).frame(width: 190, height: 30).background(Capsule().fill(.black))
            .frame(width: 230, height: 54).background(Color(white: 0.5))
    }
}
#endif

#if os(macOS)
/// The moods every form is shown going through, and what the island's line says meanwhile.
private struct GalleryBeat { let mood: Mood; let seconds: Double; var stir: Double? = nil; let label: String; let status: String; let color: Color }

// Throwaway: all the forms side by side, as frames for ffmpeg. TISHKA_PEEK_GALLERY=<dir> TISHKA_PART=<i>/<n> TISHKA_FPS=<fps>
@Test(.enabled(if: ProcessInfo.processInfo.environment["TISHKA_PEEK_GALLERY"] != nil)) @MainActor func peekGallery() throws {
    let env = ProcessInfo.processInfo.environment
    let dir = URL(fileURLWithPath: env["TISHKA_PEEK_GALLERY"]!, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let fps = Double(env["TISHKA_FPS"] ?? "") ?? 60
    let part = (env["TISHKA_PART"] ?? "0/1").split(separator: "/").compactMap { Int($0) }
    let forms = env["TISHKA_FORMS"].map { $0.split(separator: ",").compactMap { MascotForm(rawValue: String($0)) } } ?? MascotForm.allCases
    let accents = Dictionary(uniqueKeysWithValues: (env["TISHKA_ACCENTS"] ?? "").split(separator: ",").map { pair in
        let sides = pair.split(separator: "="); return (String(sides[0]), String(sides[1]))
    })
    let columns = Int(env["TISHKA_COLUMNS"] ?? "") ?? 3
    let cyan = Color(red: 0.39, green: 0.82, blue: 1), orange = Color(red: 1, green: 0.62, blue: 0.04), yellow = Color(red: 1, green: 0.84, blue: 0.04)
    let green = Color(red: 0.19, green: 0.82, blue: 0.35), red = Color(red: 1, green: 0.27, blue: 0.23), pink = Color(red: 1, green: 0.22, blue: 0.37)
    let beats: [GalleryBeat] = [
        GalleryBeat(mood: .idle, seconds: 2.0, label: "покой", status: "", color: .gray),
        GalleryBeat(mood: .listening, seconds: 2.4, label: "слушает", status: "Listening", color: orange),
        GalleryBeat(mood: .working, seconds: 5.2, stir: 1.3, label: "работает", status: "Working · api", color: cyan),
        GalleryBeat(mood: .needsYou, seconds: 4.2, label: "нужен ты", status: "Needs you · api", color: yellow),
        GalleryBeat(mood: .done, seconds: 2.6, label: "готово", status: "Done · api", color: green),
        GalleryBeat(mood: .working, seconds: 1.8, stir: 0.9, label: "работает", status: "Working · web", color: cyan),
        GalleryBeat(mood: .failed, seconds: 2.8, label: "ошибка", status: "Stopped · web", color: red),
        GalleryBeat(mood: .dance, seconds: 4.0, label: "танец", status: "Dance break", color: pink),
        GalleryBeat(mood: .sleep, seconds: 3.4, label: "сон", status: "zzz", color: .gray),
    ]
    let t0 = 1000.0
    var starts: [Double] = [], clock = t0
    for beat in beats { starts.append(clock); clock += beat.seconds }
    func lastStir(_ i: Int, upTo time: Double) -> Double {
        guard let every = beats[i].stir else { return starts[i] }
        return starts[i] + ((min(time, starts[i] + beats[i].seconds - 0.001) - starts[i]) / every).rounded(.down) * every
    }
    /// The island's own history, replayed: what `MascotTrail` would hold at `time`.
    func frame(at time: Double, look: MascotLook) -> (MascotFrame, GalleryBeat) {
        var trail = MascotTrail(mood: .idle, at: t0 - 60)
        let now = starts.lastIndex { $0 <= time } ?? 0
        for i in 0...now where i > 0 {
            var stir = starts[i]
            let last = lastStir(i, upTo: time)
            while stir <= last + 0.0001 {
                trail.note(mood: beats[i].mood, since: starts[i], stirred: stir)
                guard let every = beats[i].stir else { break }
                stir += every
            }
        }
        return (trail.frame(at: time, speaking: false, reducedMotion: false, lively: false, look: look), beats[now])
    }
    let names: [MascotForm: String] = [.whirl: "Вихрь", .aurora: "Сияние", .pulse: "Пульс", .ember: "Огонёк", .wave: "Волна", .gaze: "Взор"]
    let count = Int(((clock - t0) * fps).rounded(.down)), big = 128.0
    let only = env["TISHKA_ONLY"].map { $0.split(separator: ",").compactMap { Int($0) } }
    for n in 0..<count where n % part[1] == part[0] && (only?.contains(n) ?? true) {
        let time = t0 + Double(n) / fps
        let sheet = VStack(spacing: 18) {
            ForEach(0..<((forms.count + columns - 1) / columns), id: \.self) { row in
                HStack(spacing: 12) {
                    ForEach(forms.dropFirst(row * columns).prefix(columns), id: \.self) { form in
                        let look = MascotLook(form: form, accent: AccentPreset.color(accents[form.rawValue] ?? ""))
                        let (f, beat) = frame(at: time, look: look)
                        VStack(spacing: 6) {
                            Canvas { ctx, _ in ctx.draw(Mascot.draw(f, style: .full, size: big)) }.frame(width: big * form.aspect, height: big)
                            Text(names[form] ?? form.rawValue).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(white: 0.85))
                            HStack(spacing: 8) {
                                Canvas { ctx, _ in ctx.draw(Mascot.draw(f, style: .face, size: 22)) }.frame(width: 22 * form.aspect, height: 22)
                                Text(beat.status).font(.system(size: 12, weight: .medium)).foregroundStyle(beat.color).lineLimit(1)
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 10).frame(width: 190, height: 28).background(Capsule().fill(Color(white: 0.0)))
                                .overlay(Capsule().strokeBorder(Color(white: 0.2), lineWidth: 1))
                        }.frame(width: 268)
                    }
                }
            }
            Text(frame(at: time, look: MascotLook()).1.label).font(.system(size: 14, weight: .medium)).foregroundStyle(Color(white: 0.55))
        }.padding(.vertical, 18).padding(.horizontal, 12).background(.black)
        let renderer = ImageRenderer(content: sheet)
        renderer.scale = Double(env["TISHKA_SCALE"] ?? "") ?? 1.5
        let image = try #require(renderer.cgImage)
        let url = dir.appendingPathComponent(String(format: "%05d.png", n))
        let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        #expect(CGImageDestinationFinalize(dest))
    }
}
#endif
