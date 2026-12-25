import Foundation
@testable import TishkaCore

extension Array where Element == MenuItem {
    /// Every row, submenus included, top to bottom.
    var flat: [MenuItem] { flatMap { [$0] + $0.children.flat } }

    /// The row a click on which means `action`.
    func row(_ action: MenuAction) -> MenuItem? { flat.first { $0.action == action } }

    /// The submenu that holds the row for `action`.
    func parent(of action: MenuAction) -> MenuItem? { flat.first { $0.children.contains { $0.action == action } } }
}

enum MenuFixture {
    /// A fixed moment, so "12 min left" is arithmetic and not a race with the clock.
    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    /// A user who is already set up: connected, everything else at its default.
    static func state(_ change: (inout MenuState) -> Void = { _ in }) -> MenuState {
        var state = MenuState()
        state.now = now
        state.hooks = .connected
        change(&state)
        return state
    }

    static func menu(_ change: (inout MenuState) -> Void = { _ in }) -> [MenuItem] { buildMenu(state(change)) }

    /// States that between them reach every row the menu can show.
    static var variety: [MenuState] {
        let busy = state {
            $0.handsFree = true
            $0.mic = .muted
            $0.track = .init(player: "Music", name: "Midnight City", artist: "M83", playing: true)
            $0.focus = .work(until: now.addingTimeInterval(720))
            $0.sessions = [Tile(id: "s1", kind: .working, mark: .dot(hue: 200), tint: .working, title: "api", status: "Working")]
            $0.summary = "1 working"
            $0.settings.cameraCheck = true
            $0.settings.provider = "gemini"
            $0.settings.language = "ru"
            $0.settings.display = "builtin"
            $0.settings.dictationKey = "rightOption"
            $0.displayCount = 2
            $0.loginItem = .on
            $0.brains = [LLMCapabilities(provider: .claude, images: true, tools: true, problem: "No key yet"),
                         LLMCapabilities(provider: .gemini, images: true, tools: true)]
            $0.permissions = [.microphone: .granted, .speech: .denied, .accessibility: .notDetermined, .screen: .unavailable,
                              .calendar: .granted, .camera: .notDetermined, .automation: .denied]
            $0.wholeMac = "Override System Protections"
            $0.refusedHotKeys = [.handsFree, .chat, .micMute]
        }
        let quiet = state {
            $0.settings = Settings.decode(Data(#"{"sessions":false,"meetings":false,"music":false,"dictation":false}"#.utf8))
            $0.mic = .unavailable
            $0.islandVisible = false
            $0.focus = .rest(until: now.addingTimeInterval(60))
            $0.loginItem = .needsApproval
            $0.brains = [LLMCapabilities(provider: .local, images: true, tools: true, problem: "\u{200B}")]   // a complaint with nothing to see in it
        }
        return [MenuState(), state { $0.permissions = [.automation: .notDetermined] }, busy, quiet,
                state { $0.hooks = .outdated }, state { $0.hooks = .unreadable("why"); $0.loginItem = .off },
                state { $0.hooks = .silent("why") }, state { $0.hooks = .notConnected; $0.claudeFound = false }]
    }
}
