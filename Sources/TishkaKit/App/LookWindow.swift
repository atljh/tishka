import AppKit
import SwiftUI
import TishkaCore

/// "Appearance": every form alive side by side, his colour, and how much he moves. Each click is on the island at once.
@MainActor final class LookWindow: NSObject, NSWindowDelegate {
    private let settings: SettingsStore
    private var window: NSWindow?

    init(settings: SettingsStore) { self.settings = settings }

    func show() {
        let window = window ?? make()
        self.window = window
        window.title = tr("Appearance", "Внешний вид")
        NSApp.activate(ignoringOtherApps: true)   // the user has just asked for it in the menu
        window.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: LookView(settings: settings)))
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.appearance = NSAppearance(named: .darkAqua)   // he is light: he shows on black only
        window.backgroundColor = .black
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }

    /// Gone, not hidden: so many moving pictures must cost nothing once nobody looks.
    func windowWillClose(_ notification: Notification) {
        window?.contentViewController = nil
        window = nil
        NSColorPanel.shared.close()
    }
}

struct LookView: View {
    let settings: SettingsStore
    @Held private var hovered: MascotForm?
    @Held private var began = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Behind the window the user works in everybody stands still: seven of him take most of a core.
    @Environment(\.controlActiveState) private var active
    /// A fixed moment of the story (offscreen); nil runs on the clock.
    var at: TimeInterval?

    static let width = 696.0
    /// The balls of light in one row, the eyes under them.
    static let rows = [1.0, 2.0].map { aspect in MascotForm.allCases.filter { $0.aspect == aspect } }

    var body: some View {
        let look = settings.value.look
        VStack(spacing: 22) {
            VStack(spacing: 18) {
                VStack(spacing: 12) {
                    ForEach(Self.rows, id: \.self) { row in
                        HStack(spacing: 12) { ForEach(row, id: \.self) { form in cell(form, look) } }
                    }
                }
                .frame(width: Self.width)
                TimelineView(.animation(minimumInterval: 0.2, paused: active == .inactive)) { MoodLegend(mood: MascotReel.mood(at: at ?? $0.date.timeIntervalSince(began))) }
            }
            HStack(alignment: .top, spacing: 28) {
                AccentPicker(settings: settings)
                Spacer(minLength: 0)
                motion
            }
            if look.form == .gaze { PatternPicker(settings: settings).frame(maxWidth: .infinity, alignment: .leading) }
        }
        .padding(EdgeInsets(top: 44, leading: 28, bottom: 26, trailing: 28))
        .background(.black)
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    /// What a cell's picture depends on besides the clock.
    private struct Shown: Equatable { var look: MascotLook, reduced: Bool }

    private func cell(_ form: MascotForm, _ look: MascotLook) -> some View {
        let chosen = form == look.form, height = 92.0
        let shown = Shown(look: MascotLook(form: form, accent: look.accent, iris: look.iris), reduced: settings.value.reducesMotion(system: reduceMotion))
        return Button { settings.update { $0.form = form.rawValue } } label: {
            VStack(spacing: 10) {
                LightView(picture: MovingPicture { [began] date, height in
                    Mascot.draw(MascotReel.frame(at: date.timeIntervalSince(began), look: shown.look, reducedMotion: shown.reduced), size: height)
                }, key: shown, framesPerSecond: form == hovered ?? look.form ? 60 : 30, running: active != .inactive, at: at.map { began.addingTimeInterval($0) })
                .frame(width: height * form.aspect, height: height)
                .frame(height: 112)
                Text(verbatim: form.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(chosen ? 1 : 0.6))
            }
            .frame(maxWidth: .infinity).frame(height: 156)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white.opacity(chosen ? 0.07 : hovered == form ? 0.045 : 0)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(chosen ? 0.7 : hovered == form ? 0.25 : 0.1), lineWidth: chosen ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? form : hovered == form ? nil : hovered }
        .accessibilityLabel(Text(verbatim: form.name))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private var motion: some View {
        let chosen = ["lively", "reduced"].contains(settings.value.motion) ? settings.value.motion : "calm"
        let note = switch chosen {
        case "lively": tr("Always gently moving. Costs a little battery.", "Всегда чуть движется. Тратит немного батареи.")
        case "reduced": tr("No motion, only soft changes.", "Без движения, только мягкие переходы.")
        default: tr("Moves when something happens, then rests.", "Движется, когда что-то происходит, потом замирает.")
        }
        return VStack(alignment: .leading, spacing: 9) {
            Caption(tr("Motion", "Движение"))
            Picker("", selection: Binding(get: { chosen }, set: { id in settings.update { $0.motion = id } })) {
                Text(verbatim: tr("Calm", "Спокойно")).tag("calm")
                Text(verbatim: tr("Lively", "Живо")).tag("lively")
                Text(verbatim: tr("Still", "Без движения")).tag("reduced")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize()
            Text(verbatim: note).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
        }
    }
}

private struct Caption: View {
    var text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(verbatim: text).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.5)) }
}

/// What the light means, with the mood on show lit up: the colours are the same in every form.
struct MoodLegend: View {
    var mood: Mood

    var body: some View {
        HStack(spacing: 18) {
            entry(tr("listening", "слушает"), MoodColor.listening, .listening)
            entry(tr("working", "работает"), MoodColor.working, .working)
            entry(tr("needs you", "нужен ответ"), MoodColor.needsYou, .needsYou)
            entry(tr("done", "готово"), MoodColor.done, .done)
            entry(tr("stopped", "сбой"), MoodColor.failed, .failed)
        }
        .accessibilityHidden(true)
    }

    private func entry(_ name: String, _ color: RGBA, _ means: Mood) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color.color).frame(width: 6, height: 6)
            Text(verbatim: name).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
        }
        .opacity(mood == means ? 1 : 0.32)
    }
}

/// His colour: the form's own, one of the presets, or any other.
private struct AccentPicker: View {
    let settings: SettingsStore

    var body: some View {
        let chosen = settings.value.accent, color = AccentPreset.color(chosen)
        VStack(alignment: .leading, spacing: 9) {
            Caption(tr("Colour", "Цвет"))
            HStack(spacing: 9) {
                swatch("", tr("The form's own", "Свой у каждого облика"), chosen: color == nil) {
                    Circle().fill(AngularGradient(colors: [RGBA(hex: 0x3AA0FF), RGBA(hex: 0xA06BFF), RGBA(hex: 0xFF7A45), RGBA(hex: 0x34E0C0), RGBA(hex: 0x3AA0FF)].map(\.color),
                                                  center: .center))
                }
                ForEach(AccentPreset.all, id: \.id) { preset in
                    swatch(preset.id, preset.name, chosen: chosen == preset.id) { Circle().fill(preset.color.color) }
                }
                ColorPicker("", selection: Binding(get: { (color ?? .white).color }, set: { picked in
                    guard let c = NSColor(picked).usingColorSpace(.sRGB) else { return }
                    let setting = AccentPreset.setting(for: RGBA(c.redComponent, c.greenComponent, c.blueComponent))
                    settings.update { $0.accent = setting }
                }), supportsOpacity: false)
                .labelsHidden()
                .help(tr("Any colour", "Любой цвет"))
            }
        }
    }

    private func swatch(_ id: String, _ name: String, chosen: Bool, @ViewBuilder _ fill: () -> some View) -> some View {
        Button { settings.update { $0.accent = id } } label: {
            fill().frame(width: 18, height: 18)
                .padding(3)
                .overlay(Circle().strokeBorder(.white.opacity(chosen ? 0.9 : 0), lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: name))
        .accessibilityLabel(Text(verbatim: name))
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// A pattern of the user's own for the eyes of the Gaze, out of a file.
private struct PatternPicker: View {
    let settings: SettingsStore
    @Held private var empty = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Caption(tr("Pattern of the eyes", "Узор глаз"))
            HStack(spacing: 8) {
                Button(tr("From a file…", "Из файла…")) { choose() }
                if !settings.value.iris.isEmpty {
                    Button(tr("Remove", "Убрать")) { settings.update { $0.iris = ""; $0.irisAwake = "" } }
                }
                if empty { Text(verbatim: tr("There is no pattern in that file.", "В этом файле нет узора.")).font(.system(size: 11)).foregroundStyle(.white.opacity(0.5)) }
            }
            .controlSize(.small)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var new = settings.value
        empty = !((try? Data(contentsOf: url)).map { new.wear($0) } ?? false)
        if !empty { settings.update { $0 = new } }
    }
}

extension RGBA {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: a) }
}
