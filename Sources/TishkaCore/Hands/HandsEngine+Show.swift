import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Showing the user where to press. The steps are those of a task, with other tools and other rules: he looks, puts a ring
// round one control, and the user does the rest.
extension HandsEngine {
    /// One ring, up until the user has pressed what is in it. Whatever else happens to the screen takes it away as well,
    /// because it would soon stand round something else, and he looks again.
    /// - Returns: what the user did, for the model.
    func show(_ spot: HandsSpot, _ text: String, last: Bool, _ run: HandsRun) async throws -> String {
        var element: Int?, frame = CGRect.zero
        switch spot {
        case .area(let area): frame = area
        case .element(let id):
            guard let now = await desktop.frame(of: id) else { throw HandsError("#\(id) is not there any more; look again first") }
            (element, frame) = (id, now)
        }
        if let astray = astray(run, since: run.acts) { throw HandsError("\(astray); look again first") }
        let clicks = desktop.user.clicks
        note(text, run)
        await desktop.circle(frame, text, stays: last)
        run.acted.append(tr("Showed: \(text)", "Показал: \(text)"))
        var pressed = false
        defer { if !run.shown { desktop.uncircle(pressed: pressed) } }
        // ponytail: polled, only while a ring is up.
        while true {
            try checkpoint(run)
            let user = desktop.user
            // A little beside it counts too: so it does for many a control.
            pressed = user.clicks > clicks && user.clicked.map(frame.insetBy(dx: -4, dy: -4).contains) == true
            if pressed { return "the user pressed it" }
            if let astray = astray(run, since: run.acts) { return "not pressed: \(astray)" }
            if let element, await desktop.frame(of: element) != frame { return "it moved or went away" }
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
