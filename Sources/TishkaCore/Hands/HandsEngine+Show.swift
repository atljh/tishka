import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A ring that is up round something the user is to press or to fill in, and what becomes of it.
public struct HandsRing: Sendable {
    public enum Fate: Sendable, Equatable {
        /// The user has done what it is there for.
        case pressed, written
        /// They have done something else.
        case passed
        /// It would stand round something else by now.
        case gone
    }

    /// In pt.
    public let frame: CGRect
    /// What of the last list it is round; nil: only a place.
    public let element: HandsElement?
    /// Where an arrow to it begins: something there is to go into the ring.
    public let from: CGRect?
    /// What the user had done when it came.
    private let before: HandsUser
    /// It is round a field that has had the keyboard since: to click into that and to write there is only the beginning.
    private var entered = false

    init(round element: HandsElement?, at frame: CGRect, from: CGRect? = nil, before: HandsUser) {
        self.element = element; self.frame = frame; self.from = from; self.before = before
    }

    /// nil: it stays. The app is asked first: nothing may come between a look at the user and what is made of it.
    @MainActor public mutating func fate(on desktop: any HandsDesktop, now: () -> Date) async -> Fate? {
        var there: CGRect? = frame, field = element?.isField == true
        if let element {
            there = await desktop.frame(of: element.id)
            // The name of a file is a field as well, and a click on it is a click: it does not get the keyboard for that.
            if field, !entered, desktop.user.acts != before.acts {
                entered = await desktop.hasKeyboard(element: element.id)
                field = entered
            }
        }
        if let from {
            // Dragged there, or pressed first here and then there: over once the button is let go in the ring.
            let user = desktop.user
            if user.releases > before.releases, user.released.map({ takes($0, on: desktop.screenSize) }) == true { return .pressed }
            guard user.acts > before.acts else { return there == frame ? nil : .gone }
            let onlyClicked = user.acts - before.acts == user.clicks - before.clicks
            return onlyClicked && user.clicked.map { from.contains($0) || takes($0, on: desktop.screenSize) } == true ? nil : .passed
        }
        let user = desktop.user, acts = user.acts - before.acts, letters = user.letters - before.letters
        let hit = user.clicks > before.clicks && user.clicked.map { takes($0, on: desktop.screenSize) } == true
        if field {
            // Whatever else they do is the end of the writing, and so is a longer rest.
            let rests = user.last.map { now().timeIntervalSince($0) >= HandsLimits.writtenPause } == true
            if letters > 0, rests || acts > letters + (hit ? user.clicks - before.clicks : 0) { return .written }
            if acts > letters + (hit ? user.clicks - before.clicks : 0) { return .passed }
            return there?.origin == frame.origin ? nil : .gone   // it may grow with what is written
        }
        if hit { return .pressed }
        return acts > 0 ? .passed : there == frame ? nil : .gone
    }

    /// Whatever they have done since was scrolling.
    func onlyScrolled(_ user: HandsUser) -> Bool { user.acts > before.acts && user.scrolls - before.scrolls == user.acts - before.acts }

    /// A little beside it counts too: so it does for many a control. At the edge of the display it is all that lies between:
    /// the Apple menu opens under a pointer that is thrown into the corner, and an icon in the Dock takes a click below it.
    private func takes(_ point: CGPoint, on display: CGSize) -> Bool {
        func within(_ at: CGFloat, _ low: CGFloat, _ high: CGFloat, _ end: CGFloat) -> Bool {
            at >= (low < 16 ? 0 : low - 4) && at <= (end - high < 16 ? end : high + 4)
        }
        return within(point.x, frame.minX, frame.maxX, display.width) && within(point.y, frame.minY, frame.maxY, display.height)
    }
}

// Showing the user where to press. The steps are those of a task, with other tools and other rules: he looks, puts a ring
// round one control, and the user does the rest.
extension HandsEngine {
    /// One ring, up until the user has followed it. Whatever else happens to the screen takes it away as well, and he looks again.
    /// - Parameter from: an arrow leads from there into the ring.
    /// - Returns: what the user did, for the model.
    func show(_ spot: HandsSpot, from: CGRect? = nil, _ text: String, last: Bool, _ run: HandsRun) async throws -> String {
        var element: HandsElement?, frame = CGRect.zero
        switch spot {
        case .area(let area): frame = area
        case .element(let id):
            guard let now = await desktop.frame(of: id) else { throw HandsError("#\(id) is not there any more; look again first") }
            (element, frame) = (run.list.elements[id - 1], now)
        }
        if let astray = astray(run, since: run.acts) { throw HandsError("\(astray); look again first") }
        var ring = HandsRing(round: element, at: frame, from: from, before: desktop.user), fate: HandsRing.Fate?
        note(text, run)
        await desktop.circle(ring, text, stays: last)
        let line = tr("Showed: \(text)", "Показал: \(text)")
        if run.acted.last != line { run.saying?(text) }   // the same ring once more, since they scrolled: they have heard it
        run.acted.append(line)
        defer { if !run.shown { desktop.uncircle(pressed: fate == .pressed || fate == .written) } }
        // ponytail: polled, only while a ring is up.
        while true {
            fate = await ring.fate(on: desktop) { self.clock.now }
            try checkpoint(run)
            if fate == .pressed || fate == .written {
                run.missed = 0
                return fate == .written ? "the user wrote there" : desktop.user.right ? "the user right-clicked it" : "the user clicked it"
            }
            if let astray = astray(run, since: fate == .passed ? run.acts : desktop.user.acts) {
                run.missed = run.added.count > run.known ? 0 : run.missed + 1
                return ring.onlyScrolled(desktop.user) && run.added.count == run.known ? "the user scrolled" : "not pressed: \(astray)"
            }
            if fate == .gone { return "it moved or went away" }
            if last {
                run.shown = true
                return "ok"
            }
            try await pause(HandsLimits.showPoll)
        }
    }
}

extension HandsRun {
    /// What the model may ask for.
    var tools: [LLMTool] { showing ? HandsTools.shows : HandsTools.all }
}
