import Foundation

/// The song in a player, playing or paused.
public struct Track: Sendable, Equatable {
    /// "Spotify" or "Music".
    public var player: String
    public var name: String
    public var artist: String
    public var playing: Bool

    public init(player: String, name: String, artist: String, playing: Bool) {
        self.player = player; self.name = name; self.artist = artist; self.playing = playing
    }

    /// "Midnight City — M83", the form the island's own song line has; just the title when the artist is unknown.
    public var line: String { artist.isEmpty ? name : "\(name) — \(artist)" }
}

/// `play` and `pause` say which they mean (a spoken "pause" never starts the music); `playPause` toggles.
public enum MusicCommand: String, Sendable, CaseIterable { case play, pause, playPause, next, previous }

/// The players that are read. Declared in the order they win: between equals, Spotify.
public enum MusicPlayer: String, Sendable, CaseIterable {
    case spotify, music

    /// How the system knows the app.
    public var bundleID: String {
        switch self {
        case .spotify: "com.spotify.client"
        case .music: "com.apple.Music"
        }
    }

    /// What the user calls it: `Track.player`.
    public var name: String {
        switch self {
        case .spotify: "Spotify"
        case .music: "Music"
        }
    }

    /// Which of the players' tracks to show: the one playing, else a paused one (so it can be resumed).
    public static func current(_ tracks: [MusicPlayer: Track]) -> Track? {
        let inOrder = allCases.compactMap { tracks[$0] }
        return inOrder.first(where: \.playing) ?? inOrder.first
    }

    /// What a player says about itself, as a track. nil: it is stopped, so there is nothing in it.
    public func track(state: String?, name: String?, artist: String?) -> Track? {
        let playing: Bool
        switch state?.lowercased() {
        case "playing": playing = true
        case "paused": playing = false
        default: return nil
        }
        return Track(player: self.name, name: AmbientText.clean(name ?? ""), artist: AmbientText.clean(artist ?? ""), playing: playing)
    }
}

extension AmbientEngine {
    /// A song that changes this soon after a command the user gave is not news.
    static let musicQuiet: TimeInterval = 3
    static let musicCardID = "music"

    /// A player reported its state. nil: it stopped, or quit.
    public func player(_ player: MusicPlayer, _ track: Track?) {
        guard settings.music else { return }
        players[player] = track
        musicChanged()
    }

    /// The song to show. nil when the players are empty, and with "What's playing" off.
    public var track: Track? { MusicPlayer.current(players) }

    /// The user asked for play, pause or a skip through Tishka: what the player does next is their doing.
    public func musicCommandSent() { musicQuietUntil = now() + Self.musicQuiet }

    func musicChanged() {
        let track = self.track
        let card = track.map {
            Card(id: Self.musicCardID, kind: .music, title: $0.name.isEmpty ? $0.player : $0.name,
                 note: $0.artist.isEmpty ? nil : $0.artist, playing: $0.playing, player: $0.player)
        }
        if card != shownMusic {
            shownMusic = card
            ports.emit(card.map { .card($0) } ?? .removeCard(Self.musicCardID))
        }
        // Announced when the playing song is another one than last time. Pausing clears it, so
        // resuming says the song again. Unannounced, but taken as known: a change the user just
        // asked for, and one nobody is there to see.
        let line = track.flatMap { $0.playing ? $0.line : nil } ?? ""
        if !line.isEmpty, line != announcedSong, now() >= musicQuietUntil, !isAway {
            say(AmbientText.short(line, 26), icon: .note)
        }
        announcedSong = line
    }
}
