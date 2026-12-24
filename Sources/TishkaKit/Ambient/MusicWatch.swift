import AppKit
import TishkaCore

/// What Spotify and Music are playing. Both announce every change to the whole system, so
/// following them needs no polling and no consent.
@MainActor
final class MusicWatch: NSObject {
    private var onChange: (@MainActor (MusicPlayer, Track?) -> Void)?
    /// Players that have spoken since `start`: what they said is newer than a first read still on its way.
    private var heard: Set<MusicPlayer> = []

    private static let announcements: [Notification.Name: MusicPlayer] = [
        Notification.Name("com.spotify.client.PlaybackStateChanged"): .spotify,
        Notification.Name("com.apple.Music.playerInfo"): .music,
    ]

    var isRunning: Bool { onChange != nil }

    func start(_ onChange: @escaping @MainActor (MusicPlayer, Track?) -> Void) {
        guard !isRunning else { return }
        self.onChange = onChange
        heard = []
        for name in Self.announcements.keys {
            // Delivered at once: by default these wait until the app is active, and this app never is.
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(announced(_:)), name: name, object: nil,
                                                                suspensionBehavior: .deliverImmediately)
        }
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(quit(_:)),
                                                          name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        // A player says nothing until something changes, so what it holds already is asked for,
        // once, and only of a player the user has let Tishka talk to before: nobody is asked for
        // consent because a song happens to be on.
        for player in MusicPlayer.allCases {
            guard let process = PlayerLink.process(of: player) else { continue }
            Task { [weak self] in
                guard let held = await PlayerLink.read(player, in: process, asking: false), let self, !self.heard.contains(player) else { return }
                self.onChange?(player, held)
            }
        }
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        onChange = nil
    }

    /// What a player's announcement says. Anything on the Mac can post one, so it is believed only
    /// while that player runs, and its text is treated as any text from outside.
    nonisolated static func track(_ player: MusicPlayer, userInfo: [AnyHashable: Any]?) -> Track? {
        player.track(state: userInfo?["Player State"] as? String, name: userInfo?["Name"] as? String, artist: userInfo?["Artist"] as? String)
    }

    @objc private func announced(_ notification: Notification) {
        guard let player = Self.announcements[notification.name], PlayerLink.process(of: player) != nil else { return }
        heard.insert(player)
        onChange?(player, Self.track(player, userInfo: notification.userInfo))
    }

    @objc private func quit(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        guard let player = MusicPlayer.allCases.first(where: { $0.bundleID == app?.bundleIdentifier }) else { return }
        heard.insert(player)
        onChange?(player, nil)
    }
}
