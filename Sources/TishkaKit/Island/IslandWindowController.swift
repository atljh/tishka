import AppKit
import SwiftUI
import TishkaCore

/// Puts the island on screen and keeps it in step with `Island.snapshot`.
///
/// The panel is always exactly the shape's bounding box, carried up to the display's edge and one
/// point past it (`IslandMetrics.reach`), so a click beside the island lands on whatever is under
/// it and nothing has to watch the pointer. It is enlarged before the shape grows into new room and
/// cut back once the shape has shrunk. Inside, SwiftUI draws on a stage that keeps its place on
/// the display while the panel resizes around it.
///
/// `Settings.hidden` is the wiring's business: it calls `show()` and `hide()`. Except when his hands ask: that has to be
/// seen, so a hidden island comes up for as long as they wait for an answer.
@MainActor
public final class IslandWindowController {
    private let island: Island
    private let settings: SettingsStore
    private let panel: IslandPanel
    let model: IslandModel
    private let host: StageHostingView<IslandStage>
    private let observations = Observations()

    private var screen: NSScreen?
    /// What the panel covers now, in stage coordinates.
    private var covered = CGRect.zero
    /// Counts the moves of the shape: only the last one to land cuts the panel back.
    private var moves = 0
    private var shown = false
    private var hovering = false
    /// Where macOS' own island ended the last few times he looked,
    private var looks: [ClosedRange<CGFloat>] = []
    /// and what he goes by. `nil` while nothing tells.
    private var found: ClosedRange<CGFloat>? {
        didSet {
            if let found, found != oldValue { Log.info("macOS' island ends \(Int(-found.lowerBound)) pt left and \(Int(found.upperBound)) pt right of the camera") }
        }
    }
    private var looking = false
    private let metrics: @MainActor (NSScreen?, MascotForm) -> IslandMetrics
    private var pendingLayout: DispatchWorkItem?
    /// Brings the panel back that has stepped aside.
    private var coming: DispatchWorkItem?

    /// Which ways to talk the hint row may advertise. The wiring narrows this to what the Mac
    /// allows (the microphone, key monitoring); dictation also needs `Settings.dictation`.
    public var hints = IslandHints() {
        didSet { if hints != oldValue { refresh() } }
    }

    /// Called after the island came onto the screen or left it.
    public var onVisible: () -> Void = {}

    /// - Parameters:
    ///   - panel: tests bring one that never reaches the screen.
    ///   - metrics: and the numbers of another display.
    init(island: Island, settings: SettingsStore, panel: IslandPanel,
         metrics: @escaping @MainActor (NSScreen?, MascotForm) -> IslandMetrics = IslandWindowController.metrics) {
        self.island = island
        self.settings = settings
        self.panel = panel
        self.metrics = metrics
        var ctx = IslandContext(metrics: metrics(NSScreen.island(settings.value.display), settings.value.look.form))
        ctx.island = island
        ctx.send = { [weak island] in island?.handle($0) }
        ctx.live = true
        ctx.visible = false
        model = IslandModel(snapshot: island.snapshot, ctx: ctx)
        host = StageHostingView(rootView: IslandStage(model: model))
        host.sizingOptions = []   // the stage has one size; SwiftUI's wishes must not resize the panel

        let content = HoverView(frame: .zero)
        content.onHover = { [weak self] in self?.pointer(isOn: $0) }
        panel.contentView = content
        panel.title = AppInfo.name
        panel.onSecondaryClick = { [weak island] in island?.handle(.menu) }
        panel.onCancel = { [weak island] in island?.handle(.escape) }
        panel.onSwitchVoice = { [weak island] in island?.handle(.switchVoice) }
        panel.onClickElsewhere = { [weak self] in self?.releaseKeyboard() }

        refresh()
        track()
        settings.observe { [weak self] _, _ in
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
        panel.contentView?.addSubview(host)
        refresh()
        panel.orderFrontRegardless()
        if panel.wantsKeyboard { chatField(isUp: true) }   // shown with the chat already open
        seen()
        checkPointer()
        onVisible()
    }

    public func hide() {
        shown = false
        // The views stay out of the window for as long as it is off the screen. In it, a countdown, the microphone's
        // dot or a step of his hands would keep SwiftUI asking for frames with nothing to pace it: a whole core
        // (measured on macOS 27 in a window that was never shown).
        host.removeFromSuperview()
        panel.orderOut(nil)
        if panel.wantsKeyboard { chatField(isUp: false) }
        seen()
        setHover(false)
        onVisible()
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
                // Armed again before anything is drawn: drawing asks where the pointer is, and the answer can
                // change the snapshot. Nobody would hear of a change made in between.
                self.track()
                self.apply(self.island.snapshot, animated: true)
            }
        }
    }

    /// Draws `snapshot`: makes room, lets the shape move, then fits the panel to it.
    func apply(_ snapshot: IslandSnapshot, animated: Bool) {
        let old = model.snapshot
        var ctx = model.ctx
        ctx.metrics.island = foreseen(found ?? ctx.metrics.wide, snapshot)
        // Not animated: another display or another form may be why, and the old shape means nothing there.
        let place = IslandLayout.place(snapshot, ctx: ctx, current: animated ? model.place.rect : .null)
        let moved = place.rect != model.place.rect
        if moved { moves += 1 }
        let mine = moves
        if snapshot.question?.awaited != nil || snapshot.chat?.typing == true && !panel.wantsKeyboard { comeBack() }
        keyboard(for: snapshot)
        if animated, panel.isVisible {
            cover(covered.union(place.rect))
            withAnimation(.island) {
                if model.ctx.metrics != ctx.metrics { model.ctx.metrics = ctx.metrics }
                model.snapshot = snapshot
                model.place = place
            }
            // By the clock: on macOS 27 SwiftUI often never says that its animation is over, and the panel stayed as large as
            // the card had been. A change that moves nothing cuts nothing: an earlier shrink may still be on its way.
            if moved {
                DispatchQueue.main.asyncAfter(deadline: .now() + Dim.move + 0.05) { [weak self] in
                    guard let self, mine == self.moves else { return }
                    self.cover(self.model.place.rect)
                    self.checkPointer()
                }
            }
        } else {
            model.ctx = ctx
            model.snapshot = snapshot
            model.place = place
            cover(place.rect)
        }
        checkPointer()
        if let words = Self.news(in: snapshot, after: old) { AccessibilityNotification.Announcement(words).post() }
        // Only when one comes or goes: hidden once more while it waits, he stays hidden.
        let waits = snapshot.question?.awaited
        if settings.value.hidden, waits != old.question?.awaited { waits == nil ? hide() : show() }
    }

    /// Everything that depends on the display, the settings or the language, read afresh.
    ///
    /// ponytail: the panel is fitted at once, so a shape caught mid-shrink by a display or settings
    /// change is cut for the rest of that half second. Keep the union until it lands if anyone sees it.
    private func refresh() {
        screen = NSScreen.island(settings.value.display)
        var ctx = model.ctx
        ctx.metrics = metrics(screen, settings.value.look.form)
        ctx.hints = hints
        ctx.settings = settings.value
        ctx.language = L10n.language
        model.ctx = ctx
        host.setFrameSize(CGSize(width: ctx.metrics.stage.width, height: ctx.metrics.stage.height + IslandMetrics.overhang))
        found = measured()
        looks = found.map { [$0] } ?? []
        apply(model.snapshot, animated: false)
        lookLater()
    }

    private static func metrics(_ screen: NSScreen?, _ form: MascotForm) -> IslandMetrics {
        // No display at all (a headless session): any sane numbers, nothing is drawn anyway.
        screen?.islandMetrics(aspect: form.aspect)
            ?? NotchGeometry.metrics(for: ScreenFacts(size: CGSize(width: 1440, height: 900), menuBar: 24), aspect: form.aspect)
    }

    // MARK: - macOS' own island

    /// Where macOS' island ends. It lies over his window, and nothing says how wide it is. But the window server tells which
    /// window a press would hit, and names macOS' only where that island is. His own does not count: a line or a card of his
    /// goes round the camera. `nil` where there is no end: one window answers for all of it, the menu bar's for one, or
    /// somebody has opened the island, and that lasts a moment.
    private func measured() -> ClosedRange<CGFloat>? {
        let m = model.ctx.metrics
        guard m.layout == .island, let screen else { return nil }
        let window = { [panel] (x: CGFloat) in panel.window(at: CGPoint(x: screen.centreX + x, y: screen.frame.maxY - m.top - m.bar / 2)) }
        let camera = window(0)
        // Outwards, and then to the point. A second activity has a circle of its own, which may stand a little apart.
        func end(_ side: CGFloat) -> CGFloat? {
            var end = m.shortest
            for x in stride(from: end + 8, through: m.farthest, by: 8) where x <= end + 24 && window(side * x) == camera { end = x }
            guard end + 8 <= m.farthest else { return nil }
            for step in [4, 2, 1] as [CGFloat] where window(side * (end + step)) == camera { end += step }
            return end
        }
        guard let left = end(-1), let right = end(1) else { return nil }
        return -left...right
    }

    /// He knows before macOS does what his own microphone and his look at the screen will make of its island.
    private func foreseen(_ island: ClosedRange<CGFloat>, _ snapshot: IslandSnapshot) -> ClosedRange<CGFloat> {
        IslandLayout.widensSystemsIsland(snapshot) ? island.joined(with: model.ctx.metrics.wide) : island
    }

    /// Once a second, while someone can see him. There is nothing to be told by.
    private func lookLater() {
        guard !looking, model.ctx.visible, model.ctx.metrics.layout == .island else { return }
        looking = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            looking = false
            look()
            lookLater()
        }
    }

    func look() {
        guard let now = measured() else { return }
        let metrics = model.ctx.metrics, old = found ?? metrics.wide
        looks = (looks + [foreseen(now, model.snapshot)]).suffix(3)
        // He gives way at once, and comes back once it has been smaller for a while. Not from under the pointer.
        let new = (hovering ? looks + [old] : looks).reduce(now) { $0.joined(with: $1) }
        // The pointer on it makes it 4 pt longer, all round: that is no reason to move.
        guard max(abs(new.lowerBound - old.lowerBound), abs(new.upperBound - old.upperBound)) > 5 * metrics.unit else { return }
        found = new
        apply(model.snapshot, animated: true)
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

    /// Off the screen for so many seconds: his hands are about to press what lies under the card. It comes back by itself,
    /// whatever becomes of them, and at once with something the user has to see.
    public func stepAside(for seconds: Double) {
        guard shown else { return }
        panel.orderOut(nil)
        coming?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.comeBack() }
        coming = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    private func comeBack() {
        guard let coming else { return }
        coming.cancel()
        self.coming = nil
        refront()
        checkPointer()
    }

    /// The mascot moves only while someone can see him.
    private func seen() {
        let visible = shown && panel.occlusionState.contains(.visible)
        if model.ctx.visible != visible { model.ctx.visible = visible }
        lookLater()
    }

    // MARK: - Pointer and keyboard

    /// What the window server says. macOS' own island lies over the card round it: a pointer that goes onto that has left the
    /// panel, and not the card.
    private func pointer(isOn on: Bool) {
        if !on, let own = model.ctx.metrics.systemsIsland, let screen,
           Self.pointer(panel.pointer, isOver: panel.frame.intersection(screen.global(own))) { return }
        setHover(on)
    }

    private func setHover(_ on: Bool) {
        guard on != hovering else { return }
        hovering = on
        island.handle(.hover(on))
    }

    /// A panel that resizes under a still pointer gets no enter or exit event: ask where the pointer is.
    private func checkPointer() {
        setHover(panel.isVisible && Self.pointer(panel.pointer, isOver: panel.frame))
    }

    /// A mouse location's y is the top of the pixel row the pointer is in (pushed against the
    /// display's top edge it equals the display's height), so a plain `contains` is a row off.
    /// `NSMouseInRect` is not.
    nonisolated static func pointer(_ location: CGPoint, isOver frame: CGRect) -> Bool {
        NSMouseInRect(location, frame, false)
    }

    /// The panel takes the keyboard when the chat's text field comes and gives it up when the field goes.
    private func keyboard(for snapshot: IslandSnapshot) {
        let typing = snapshot.chat?.typing == true
        guard typing != panel.wantsKeyboard else { return }
        panel.wantsKeyboard = typing
        if !typing { releaseKeyboard() } else if panel.isVisible { chatField(isUp: true) }
    }

    /// The chat's text field has come onto the screen, or left it with the whole island. A chat does not fold over words in
    /// its field, but the island knows of them only what it hears, and forgets that with every chat that closes.
    private func chatField(isUp: Bool) {
        if isUp { panel.makeKey() }
        // Words left from before must not cut short what the user is saying to him.
        let speaking = isUp && island.snapshot.chat?.listening == true
        if !model.ctx.draft.text.isEmpty, !speaking { island.handle(.typing(isUp)) }
    }

    /// Hands the keyboard back to the app in front, at once. The chat stays as it is, and a click on its text field takes
    /// the keyboard again. For Tishka's hands: they press no key while a window of his own would get it.
    public func releaseKeyboard() {
        guard panel.holdsKeyboard else { return }
        // A key window hands the keyboard back only by leaving the screen.
        panel.orderOut(nil)
        refront()
        checkPointer()
    }

    public var hasKeyboard: Bool { panel.isKeyWindow }
    /// The user is in the middle of a message to him.
    public var isWriting: Bool { hasKeyboard && !model.ctx.draft.text.isEmpty }

    /// Gives the chat's text field the keyboard again, if the chat is open and the keyboard has gone elsewhere: released,
    /// or taken by an app the user clicked. For the menu's "Type to Tishka".
    public func takeKeyboard() {
        comeBack()
        if panel.wantsKeyboard, panel.isVisible { panel.makeKey() }
    }

    /// What VoiceOver is told: a new question, a notice, a reply.
    static func news(in snapshot: IslandSnapshot, after old: IslandSnapshot) -> String? {
        if let question = snapshot.question, question.session != old.question?.session || question.text != old.question?.text {
            return question.title + ". " + question.text
        }
        guard let chat = snapshot.chat, !chat.replying else { return nil }
        if let notice = chat.notice, notice != old.chat?.notice { return notice }
        // In one piece, once it is all there.
        return old.chat?.replying == true && !chat.reply.isEmpty ? chat.reply : nil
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
