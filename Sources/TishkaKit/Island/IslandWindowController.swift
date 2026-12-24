import AppKit
import SwiftUI
import TishkaCore

/// Puts the island on screen and keeps it in step with `Island.snapshot`.
///
/// The panel is always exactly the shape's bounding box, carried up to the display's edge and one
/// point past it (`IslandMetrics.reach`), so a click beside the island lands on whatever is under
/// it and nothing has to watch the mouse. It is enlarged before the shape grows into new room and
/// cut back once the shape has shrunk. Inside, SwiftUI draws on a stage that keeps its place on
/// the display while the panel resizes around it.
///
/// `Settings.hidden` is the wiring's business: it calls `show()` and `hide()`.
@MainActor
public final class IslandWindowController {
    private let island: Island
    private let settings: SettingsStore
    private let panel = IslandPanel()
    private let model: IslandModel
    private let host: StageHostingView<IslandStage>
    private let observations = Observations()

    private var screen: NSScreen?
    /// What the panel covers now, in stage coordinates.
    private var covered = CGRect.zero
    /// Counts changes, so only the last animation to finish cuts the panel back.
    private var generation = 0
    private var shown = false
    private var hovering = false
    private var pendingLayout: DispatchWorkItem?

    /// Which ways to talk the hint row may advertise. The wiring narrows this to what the Mac
    /// allows (the microphone, key monitoring); dictation also needs `Settings.dictation`.
    public var hints = IslandHints() {
        didSet { if hints != oldValue { refresh() } }
    }

    /// Keeps the island out of screenshots and screen sharing. Off unless the user asks for it.
    public var hiddenFromCapture = false {
        didSet { panel.sharingType = hiddenFromCapture ? .none : .readOnly }
    }

    public init(island: Island, settings: SettingsStore) {
        self.island = island
        self.settings = settings
        var ctx = IslandContext(metrics: Self.metrics(NSScreen.island(settings.value.display)))
        ctx.island = island
        ctx.send = { [weak island] in island?.handle($0) }
        ctx.live = true
        ctx.visible = false
        model = IslandModel(snapshot: island.snapshot, ctx: ctx)
        host = StageHostingView(rootView: IslandStage(model: model))
        host.sizingOptions = []   // the stage has one size; SwiftUI's wishes must not resize the panel

        let content = HoverView(frame: .zero)
        content.addSubview(host)
        content.onHover = { [weak self] in self?.setHover($0) }
        panel.contentView = content
        panel.title = AppInfo.name
        panel.onSecondaryClick = { [weak island] in island?.handle(.menu) }
        panel.onCancel = { [weak island] in island?.handle(.closeChat) }

        refresh()
        track()
        settings.observe { [weak self] old, new in
            guard old.display != new.display || old.language != new.language || old.dictation != new.dictation
                    || old.dictationKey != new.dictationKey else { return }
            // After the other observers: one of them is who sets `L10n.language`.
            DispatchQueue.main.async { self?.refresh() }
        }
        // Displays report a change in bursts (a lid, a cable, a resolution): lay out once it is quiet.
        observations.on(NSApplication.didChangeScreenParametersNotification) { [weak self] in self?.layoutSoon() }
        observations.on(NSWorkspace.activeSpaceDidChangeNotification, in: NSWorkspace.shared.notificationCenter) { [weak self] in self?.refront() }
        observations.on(NSWorkspace.didWakeNotification, in: NSWorkspace.shared.notificationCenter) { [weak self] in self?.refront() }
        observations.on(NSWindow.didChangeOcclusionStateNotification, object: panel) { [weak self] in self?.seen() }
    }

    /// Puts the island on screen, above everything, without taking focus.
    public func show() {
        shown = true
        refresh()
        panel.orderFrontRegardless()
        if panel.wantsKeyboard { panel.makeKey() }   // shown with the chat's text field already open
        seen()
        checkPointer()
    }

    public func hide() {
        shown = false
        panel.orderOut(nil)
        seen()
        setHover(false)
    }

    public var isVisible: Bool { panel.isVisible }

    /// The panel itself, for tests.
    var window: IslandPanel { panel }

    // MARK: - Following the island

    /// One observation, re-armed after every change. Views never observe the island's snapshot
    /// themselves: the panel has to be resized before they draw it.
    private func track() {
        withObservationTracking { _ = island.snapshot } onChange: { [weak self] in
            // The change has not happened yet; read it on the next turn.
            Task { @MainActor in
                guard let self else { return }
                self.apply(self.island.snapshot, animated: true)
                self.track()
            }
        }
    }

    /// Draws `snapshot`: makes room, lets the shape move, then fits the panel to it.
    func apply(_ snapshot: IslandSnapshot, animated: Bool) {
        let old = model.snapshot
        let place = IslandLayout.place(snapshot, ctx: model.ctx)
        generation += 1
        let mine = generation
        keyboard(for: snapshot)
        if animated, panel.isVisible {
            cover(covered.union(place.rect))
            withAnimation(.island, completionCriteria: .logicallyComplete) {
                model.snapshot = snapshot
                model.place = place
            } completion: { [weak self] in
                guard let self, mine == self.generation else { return }
                self.cover(place.rect)
                self.checkPointer()
            }
        } else {
            model.snapshot = snapshot
            model.place = place
            cover(place.rect)
        }
        checkPointer()
        announce(snapshot.question, after: old.question)
    }

    /// Everything that depends on the display, the settings or the language, read afresh.
    ///
    /// ponytail: the panel is fitted at once, so a shape caught mid-shrink by a display or language
    /// change is cut for the rest of that half second. Keep the union until it lands if anyone sees it.
    private func refresh() {
        screen = NSScreen.island(settings.value.display)
        var ctx = model.ctx
        ctx.metrics = Self.metrics(screen)
        ctx.hints = hints
        ctx.dictation = settings.value.dictation
        ctx.dictationKey = settings.value.dictationKey
        ctx.language = L10n.language
        model.ctx = ctx
        host.setFrameSize(CGSize(width: ctx.metrics.stage.width, height: ctx.metrics.stage.height + IslandMetrics.overhang))
        apply(model.snapshot, animated: false)
    }

    private static func metrics(_ screen: NSScreen?) -> IslandMetrics {
        // No display at all (a headless session): any sane numbers, nothing is drawn anyway.
        screen?.islandMetrics ?? NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1440, height: 900), menuBar: 24))
    }

    private func layoutSoon() {
        pendingLayout?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingLayout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    // MARK: - The panel

    /// Moves the panel over `rect` (stage coordinates) and keeps the stage where it was on the display.
    private func cover(_ rect: CGRect) {
        covered = rect
        guard let screen else { return }
        let frame = screen.global(model.ctx.metrics.reach(rect))
        panel.setFrame(screen.backingAlignedRect(frame, options: .alignAllEdgesOutward), display: false)
        let size = host.frame.size
        host.setFrameOrigin(CGPoint(x: screen.centreX - size.width / 2 - panel.frame.minX,
                                    y: screen.frame.maxY + IslandMetrics.overhang - size.height - panel.frame.minY))
    }

    private func refront() {
        if shown { panel.orderFrontRegardless() }
    }

    /// The mascot moves only while someone can see him.
    private func seen() {
        let visible = shown && panel.occlusionState.contains(.visible)
        if model.ctx.visible != visible { model.ctx.visible = visible }
    }

    // MARK: - Pointer and keyboard

    private func setHover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        island.handle(.hover(on))
    }

    /// A panel that resizes under a still pointer gets no enter or exit event: ask where the pointer is.
    private func checkPointer() {
        setHover(panel.isVisible && Self.pointer(NSEvent.mouseLocation, isOver: panel.frame))
    }

    /// A mouse location's y is the top of the pixel row the pointer is in (pushed against the
    /// display's top edge it equals the display's height), so a plain `contains` is a row off.
    /// `NSMouseInRect` is not.
    nonisolated static func pointer(_ location: CGPoint, isOver frame: CGRect) -> Bool {
        NSMouseInRect(location, frame, false)
    }

    /// The panel is key exactly while the chat's text field shows.
    private func keyboard(for snapshot: IslandSnapshot) {
        let typing = snapshot.chat?.typing == true
        guard typing != panel.wantsKeyboard else { return }
        panel.wantsKeyboard = typing
        if typing {
            if panel.isVisible { panel.makeKey() }
        } else if panel.isKeyWindow {
            // A key window hands the keyboard back to the app in front only by leaving the screen.
            panel.orderOut(nil)
            refront()
        }
    }

    private func announce(_ question: Question?, after old: Question?) {
        guard let question, question.session != old?.session || question.text != old?.text else { return }
        let words: String = question.title + ". " + question.text
        AccessibilityNotification.Announcement(words).post()
    }
}

/// Notification observers that are removed when their owner goes away. Used from the main actor only.
private final class Observations {
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    func on(_ name: Notification.Name, in center: NotificationCenter = .default, object: AnyObject? = nil, _ handler: @escaping @MainActor @Sendable () -> Void) {
        tokens.append((center, center.addObserver(forName: name, object: object, queue: .main) { _ in
            MainActor.assumeIsolated { handler() }
        }))
    }

    deinit {
        for (center, token) in tokens { center.removeObserver(token) }
    }
}
