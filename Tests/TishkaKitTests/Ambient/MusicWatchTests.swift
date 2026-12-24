import AppKit
import Testing
import TishkaCore
@testable import TishkaKit

@Suite struct MusicWatchTests {
    init() { _ = AmbientSandbox.home }

    // MARK: What a player announces

    @Test func spotifysAnnouncementBecomesATrack() {
        let info: [AnyHashable: Any] = [
            "Player State": "Playing", "Name": "Midnight City", "Artist": "M83", "Album": "Hurry Up, We're Dreaming",
            "Track ID": "spotify:track:1eyzqe2QqGZUmfcPZtrIyt", "Duration": 243_960, "Playback Position": 12.5, "Popularity": 77,
        ]
        #expect(MusicWatch.track(.spotify, userInfo: info) == Track(player: "Spotify", name: "Midnight City", artist: "M83", playing: true))
    }

    @Test func musicsAnnouncementBecomesATrack() {
        let info: [AnyHashable: Any] = [
            "Player State": "Paused", "Name": "Teardrop", "Artist": "Massive Attack", "Album": "Mezzanine",
            "Total Time": 330_000, "Store URL": "itmss://itunes.com/album?p=1", "PersistentID": 123,
        ]
        #expect(MusicWatch.track(.music, userInfo: info) == Track(player: "Music", name: "Teardrop", artist: "Massive Attack", playing: false))
    }

    @Test func aStoppedOrSilentPlayerHasNoTrack() {
        #expect(MusicWatch.track(.spotify, userInfo: ["Player State": "Stopped", "Name": "Old"]) == nil)
        #expect(MusicWatch.track(.spotify, userInfo: [:]) == nil)
        #expect(MusicWatch.track(.music, userInfo: nil) == nil)
        #expect(MusicWatch.track(.music, userInfo: ["Player State": 1, "Name": "Song"]) == nil, "a state that is not text")
    }

    @Test func whateverAnAnnouncementHoldsItIsOnlyEverOneCleanLine() {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Line one\nLine two\u{202E}", "Artist": 42]
        #expect(MusicWatch.track(.spotify, userInfo: info) == Track(player: "Spotify", name: "Line one Line two", artist: "", playing: true))
        let long: [AnyHashable: Any] = ["Player State": "Playing", "Name": String(repeating: "a", count: 5000), "Artist": "b"]
        #expect(MusicWatch.track(.spotify, userInfo: long)?.name.count == 80)
    }
}
