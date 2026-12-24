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

    /// Gone, not hidden: six moving pictures must cost nothing once nobody looks.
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
    /// A fixed moment of the story (offscreen); nil runs on the clock.
    var at: TimeInterval?

    static let cell = CGSize(width: 224, height: 156)

    var body: some View {
        let look = settings.value.look
        VStack(spacing: 22) {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: at != nil)) { timeline in
                let time = at ?? max(0, timeline.date.timeIntervalSince(began))
                VStack(spacing: 18) {
                    Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                        ForEach(0..<2, id: \.self) { row in
                            GridRow {
                                ForEach(MascotForm.allCases.dropFirst(row * 3).prefix(3), id: \.self) { form in cell(form, look, time) }
                            }
                        }
                    }
                    MoodLegend(mood: MascotReel.mood(at: time))
                }
            }
            HStack(alignment: .top, spacing: 28) {
                AccentPicker(settings: settings)
                Spacer(minLength: 0)
                motion
            }
        }
        .padding(EdgeInsets(top: 44, leading: 28, bottom: 26, trailing: 28))
        .background(.black)
        .environment(\.colorScheme, .dark)
        .fixedSize()
    }

    private func cell(_ form: MascotForm, _ look: MascotLook, _ time: TimeInterval) -> some View {
        let chosen = form == look.form, height = 92.0
        let frame = MascotReel.frame(at: time, look: MascotLook(form: form, accent: look.accent),
                                     reducedMotion: settings.value.reducesMotion(system: reduceMotion))
        return Button { settings.update { $0.form = form.rawValue } } label: {
            VStack(spacing: 10) {
                // The forms glow past their box: the picture gets the whole cell to do it in.
                Canvas { context, size in
                    context.translateBy(x: (size.width - height * form.aspect) / 2, y: (size.height - height) / 2)
                    context.draw(Mascot.draw(frame, style: .full, size: height))
                }
                .frame(width: Self.cell.width, height: 112)
                Text(verbatim: form.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white.opacity(chosen ? 1 : 0.6))
            }
            .frame(width: Self.cell.width, height: Self.cell.height)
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
private struct MoodLegend: View {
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
