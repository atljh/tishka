import AppKit
import AVFoundation
import Foundation
import SwiftUI
import Testing
import TishkaCore
@testable import TishkaKit

@Suite struct IslandThemeTests {
    @Test(arguments: [(335.0, 0xDD3C7F), (162.5, 0x3CDDAE), (245.0, 0x493CDD), (310.0, 0xDD3CC2), (0.0, 0xDD3C3C), (360.0, 0xDD3C3C), (-50.0, 0xDD3CC2)])
    func aProjectColourIsHSL70And55(hue: Double, hex: Int) {
        let colour = Ink.project(hue: hue)
        let got = (Int((colour.r * 255).rounded()) << 16) | (Int((colour.g * 255).rounded()) << 8) | Int((colour.b * 255).rounded())
        #expect(got == hex, "hue \(hue): #\(String(got, radix: 16))")
    }

    @Test func aHueThatIsNoNumberIsAColourAllTheSame() {
        for hue in [Double.nan, .infinity, -.infinity] { #expect(Ink.project(hue: hue) == Ink.project(hue: 0)) }
    }

    @Test func everyIconNamesASymbolThisSystemHas() {
        let names = LineIcon.allCases.compactMap(\.symbol) + TileIcon.allCases.map(\.symbol)
        for name in names {
            #expect(NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil, "no symbol named \(name)")
        }
        #expect(LineIcon.dot.symbol == nil)   // drawn as a dot, not a glyph
    }

    @Test func increaseContrastMovesGreysTowardsWhite() {
        #expect(Ink(strong: true) != Ink())
        #expect(Tint.allCases.count == 10)   // a new tint needs a colour in `Ink.color`
    }
}

@Suite struct ChimeTests {
    @Test(arguments: [(Chime.needsYou, 0.37), (.done, 0.48), (.failed, 0.37)])
    func lengthAndLoudness(chime: Chime, seconds: Double) {
        let samples = ChimeSynth.samples(chime)
        #expect(abs(ChimeSynth.duration(chime) - seconds) < 1e-9)
        #expect(samples.count == Int((seconds * 44_100).rounded()))
        let peak = samples.map(abs).max() ?? 0
        #expect(peak > 0.13 && peak < 0.16, "peak \(peak)")
        // It starts and ends in silence: no click.
        #expect(samples.prefix(8).allSatisfy { abs($0) < 0.001 })
        #expect(samples.suffix(8).allSatisfy { abs($0) < 0.001 })
    }

    @Test func theEnvelopeRisesFastAndFadesSlowly() {
        #expect(ChimeSynth.gain(at: -0.001) == 0)
        #expect(abs(ChimeSynth.gain(at: 0) - 0.0001) < 1e-9)
        #expect(abs(ChimeSynth.gain(at: 0.01) - 0.15) < 1e-9)
        #expect(abs(ChimeSynth.gain(at: 0.2499) - 0.0001) < 1e-5)
        #expect(ChimeSynth.gain(at: 0.255) == 0.0001)
        #expect(ChimeSynth.gain(at: 0.26) == 0)
        let rising = stride(from: 0.0, to: 0.01, by: 0.001).map(ChimeSynth.gain)
        let falling = stride(from: 0.01, to: 0.25, by: 0.01).map(ChimeSynth.gain)
        #expect(rising == rising.sorted() && falling == falling.sorted(by: >))
        // Exponential, as in the recipe: half way through the fade it is the geometric mean, far below the arithmetic one.
        #expect(abs(ChimeSynth.gain(at: 0.13) - (0.15 * 0.0001).squareRoot()) < 1e-6)
    }

    @Test func theNotesAreTheOnesInTheRecipe() {
        #expect(ChimeSynth.notes(.needsYou) == [880, 1175])
        #expect(ChimeSynth.notes(.done) == [660, 880, 1320])
        #expect(ChimeSynth.notes(.failed) == [330, 247])
        // Before the second note starts only the first sounds: count its zero crossings.
        for chime in Chime.allCases {
            let alone = ChimeSynth.samples(chime).prefix(Int(0.11 * 44_100))
            let crossings = zip(alone, alone.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
            let expected = 2 * ChimeSynth.notes(chime)[0] * 0.11
            #expect(abs(Double(crossings) - expected) <= 2, "\(chime): \(crossings) crossings, expected about \(expected)")
        }
    }

    /// The engine here renders into memory: no output device is opened, and nothing sounds.
    @Test func theOutputDeviceIsOpenedOffTheMainThread() async throws {
        let (engines, made) = AsyncStream<Bool>.makeStream()
        let chimes = Chimes {
            made.yield(Thread.isMainThread)
            let engine = AVAudioEngine(), format = AVAudioFormat(standardFormatWithSampleRate: ChimeSynth.sampleRate, channels: 2)!
            do { try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096) } catch { Issue.record(error) }
            return engine
        }
        await MainActor.run { chimes.play(.done) }
        #expect(await engines.first { _ in true } == false)
    }

    @Test func buffersHoldTheSamples() throws {
        for chime in Chime.allCases {
            let buffer = try #require(ChimeSynth.buffer(chime))
            let samples = ChimeSynth.samples(chime)
            #expect(Int(buffer.frameLength) == samples.count)
            #expect(buffer.format.sampleRate == 44_100 && buffer.format.channelCount == 1)
            let data = try #require(buffer.floatChannelData)
            #expect(data[0][samples.count / 3] == samples[samples.count / 3])
        }
    }
}

@Suite struct MirrorTests {
    @Test func theCameraIsOpenedOnlyWithAUsageStringAndPermission() {
        #expect(MirrorAvailability.check(hasUsageString: true, status: .authorized) == .ready)
        for status in [AVAuthorizationStatus.notDetermined, .denied, .restricted] {
            #expect(MirrorAvailability.check(hasUsageString: true, status: status) == .notAllowed)
        }
        // Without the string the answer does not depend on the status, which is then never asked for.
        #expect(MirrorAvailability.check(hasUsageString: false, status: .authorized) == .needsBundle)
    }

    @Test func theCameraIsLetGoWhileNobodySeesTheIsland() {
        var ctx = IslandContext(metrics: IslandRenderer.metrics(notch: false))
        ctx.live = true
        #expect(MirrorView.availability(ctx) == .current)
        ctx.visible = false   // hidden, or covered
        #expect(MirrorView.availability(ctx) == nil)
        ctx.visible = true
        ctx.live = false      // measuring, and pictures
        #expect(MirrorView.availability(ctx) == nil)
    }

    @Test func aBareBinaryNeedsTheBundle() {
        // The test runner has no NSCameraUsageDescription, like `swift run tishka`.
        #expect(Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") == nil)
        #expect(MirrorAvailability.current == .needsBundle)
    }
}

@MainActor @Suite struct MascotViewTests {
    private let start = Date(timeIntervalSinceReferenceDate: 1000)
    private func snapshot(_ mood: Mood, after previous: Mood, since: TimeInterval) -> IslandSnapshot {
        var snapshot = IslandSnapshot()
        snapshot.mood = mood
        snapshot.previousMood = previous
        snapshot.moodSince = start.addingTimeInterval(since)
        return snapshot
    }

    /// He goes from work to a question and back to work within a third of a second. Each time the picture starts from the
    /// one on screen: the moods in it, and how much of each, are the same a moment before and a moment after.
    @Test func aChangeInTheMiddleOfAChangeStartsFromWhatIsOnScreen() {
        let memory = MascotMemory()
        var trail = memory.trail(of: snapshot(.working, after: .idle, since: 0), stirredAt: start)
        func mix(at instant: Date) -> [String] {
            MascotInput(trail: trail).frame(at: instant).blend(over: 0.45).map { "\($0.span.mood) \(($0.weight * 1000).rounded())" }
        }
        for (mood, previous, since) in [(Mood.needsYou, Mood.working, 0.2), (.working, .needsYou, 0.35)] {
            let instant = start.addingTimeInterval(since), before = mix(at: instant)
            trail = memory.trail(of: snapshot(mood, after: previous, since: since), stirredAt: instant)
            #expect(trail.spans.last?.mood == mood)
            #expect(before.count > 1 && mix(at: instant) == before)
        }
    }

    /// Nothing cuts into his light, whatever form he takes: the view shows as much of it as a canvas with room to spare.
    @Test(arguments: MascotForm.allCases) func heIsDrawnWhole(_ form: MascotForm) throws {
        func light(_ view: some View) throws -> Double {
            let image = NSBitmapImageRep(cgImage: try #require(ImageRenderer(content: view).cgImage))
            return (0..<image.pixelsHigh).reduce(0) { sum, y in
                (0..<image.pixelsWide).reduce(sum) { $0 + Double(image.colorAt(x: $1, y: y)?.alphaComponent ?? 0) }
            }
        }
        let height: CGFloat = 24, width = height * form.aspect, room: CGFloat = 12
        for mood in Mood.allCases {
            let trail = MascotMemory().trail(of: snapshot(mood, after: .idle, since: 0), stirredAt: start)
            let input = MascotInput(trail: trail, look: MascotLook(form: form)), moment = start.addingTimeInterval(0.87)
            let whole = try light(Image(decorative: #require(VectorPainter().image(
                Mascot.draw(input.frame(at: moment), style: .full, size: height), size: CGSize(width: width + 2 * room, height: height + 2 * room),
                origin: CGPoint(x: room, y: room), scale: 1)), scale: 1))
            let shown = try light(MascotView(input: input, at: moment).frame(width: width, height: height).padding(room))
            #expect(whole > 0 && abs(shown - whole) < 0.001 * whole, "\(mood): \(shown) of \(whole)")
        }
    }

    /// His clock starts over when the input changes, and views are rebuilt for many reasons.
    @Test func hearingTheSameThingAgainChangesNothing() {
        let memory = MascotMemory(), working = snapshot(.working, after: .idle, since: 0)
        func input(stirred: TimeInterval = 0, _ change: (inout MascotInput) -> Void = { _ in }) -> MascotInput {
            var input = MascotInput(trail: memory.trail(of: working, stirredAt: start.addingTimeInterval(stirred)))
            change(&input)
            return input
        }
        let first = input()
        #expect(input() == first)
        #expect(input { $0.look.form = .gaze } != first && input { $0.look.accent = RGBA(hex: 0xFF6BA8) } != first)
        #expect(input { $0.lively = true } != first && input { $0.reducedMotion = true } != first && input { $0.speaking = true } != first)
        #expect(input(stirred: 5) != first)
    }

    @Test func whatHeIsToldReachesHisFrame() {
        let look = MascotLook(form: .wave, accent: RGBA(hex: 0xFF6BA8))
        let trail = MascotMemory().trail(of: snapshot(.working, after: .sleep, since: 1), stirredAt: start.addingTimeInterval(3))
        let frame = MascotInput(trail: trail, look: look, speaking: true, lively: true, reducedMotion: true).frame(at: start.addingTimeInterval(4))
        #expect(frame == MascotFrame(time: 1004, mood: .working, moodStart: 1001, previous: .sleep, stirred: 1003, speaking: true,
                                     reducedMotion: true, lively: true, look: look, before: Array(trail.spans.dropLast())))
    }
}

@Suite struct SmallRuleTests {
    @Test func theCountdownIsTheShareOfTimeLeft() {
        #expect(CountdownBar.fraction(left: 60, of: 120) == 0.5)
        #expect(CountdownBar.fraction(left: 200, of: 120) == 1)
        #expect(CountdownBar.fraction(left: -3, of: 120) == 0)
        #expect(CountdownBar.fraction(left: 10, of: 0) == 0)
    }

    /// Entries too close together would have SwiftUI ask for a frame, and another, for the two minutes a request may wait.
    /// In a window off the screen that is tens of thousands of layouts a second.
    @MainActor @Test func betweenTicksOfTheCountdownNothingRuns() async throws {
        final class Host: NSHostingView<CountdownBar> {
            var layouts = 0
            override func layout() { layouts += 1; super.layout() }
        }
        let host = Host(rootView: CountdownBar(asked: Date(), deadline: Date().addingTimeInterval(120)))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 200, height: 20), styleMask: [.borderless], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let began = Date()
        window.contentView = host
        try await Task.sleep(nanoseconds: 1_000_000_000)
        // A busy machine may take a minute over this second, and the bar ticks on in it.
        let seconds = Date().timeIntervalSince(began)
        #expect(host.layouts > 0 && Double(host.layouts) < 1000 * seconds, "\(host.layouts) layouts in \(seconds) s")
        window.contentView = nil
    }

    @MainActor @Test func nobodyFollowsTheMicrophoneWhileTheIslandIsNotSeen() {
        let island = Island(stateFile: nil)
        var ctx = IslandContext(metrics: IslandRenderer.metrics(notch: false))
        ctx.island = island
        for (visible, level) in [(true, 0.8), (false, 0.4)] {
            ctx.visible = visible
            nonisolated(unsafe) var redrawn = false
            withObservationTracking { _ = ctx.loudness } onChange: { redrawn = true }
            island.setLevel(level)
            #expect(island.level == level && redrawn == visible && ctx.loudness == (visible ? level : 0))
        }
    }

    @Test func aChatMessageIsTrimmedAndCapped() {
        #expect(ChatField.message("  hello \n") == "hello")
        #expect(ChatField.message(" \n\t ") == nil)
        #expect(ChatField.message("") == nil)
        // Capped by character, so a flag or an accented letter is never cut in half.
        let long = String(repeating: "🇺🇦é", count: 3000)
        let sent = ChatField.message(long)
        #expect(sent?.count == ChatField.limit)
        #expect(sent.map { long.hasPrefix($0) } == true)
    }

    /// A key is known by what it says with Command held: on most layouts that are not Latin, the Latin letter.
    /// The event is only asked, never posted.
    @Test func editingShortcutsMapToTheirActions() throws {
        func action(_ says: String, _ letter: String, _ flags: NSEvent.ModifierFlags) throws -> Selector? {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                                         characters: says, charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0)
            return IslandPanel.editAction(for: try #require(event))
        }
        // The keys X, C, V, A and Z on the American, Russian, Greek and Hebrew layouts.
        for letters in ["xcvaz", "чсмфя", "χψωαζ", "סבהשז"].map(Array.init) {
            #expect(try action("x", String(letters[0]), .command) == #selector(NSText.cut(_:)))
            #expect(try action("c", String(letters[1]), .command) == #selector(NSText.copy(_:)))
            #expect(try action("v", String(letters[2]), .command) == #selector(NSText.paste(_:)))
            #expect(try action("a", String(letters[3]), .command) == #selector(NSText.selectAll(_:)))
            #expect(try action("z", String(letters[4]), .command) == Selector(("undo:")))
            #expect(try action("Z", String(letters[4]).uppercased(), [.command, .shift]) == Selector(("redo:")))
        }
        #expect(try action("V", "V", [.command, .capsLock]) == #selector(NSText.paste(_:)))
        #expect(try action("c", "c", [.command, .option]) == nil)
        #expect(try action("c", "c", []) == nil)
    }
}
