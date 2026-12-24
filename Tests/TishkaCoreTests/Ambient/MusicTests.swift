import Foundation
import Testing
@testable import TishkaCore

@MainActor @Suite struct AmbientMusicTests {
    private func rig() -> AmbientRig { AmbientRig(AmbientRig.quiet { $0.music = true }) }

    private func track(_ name: String = "Midnight City", _ artist: String = "M83", player: MusicPlayer = .spotify, playing: Bool = true) -> Track {
        Track(player: player.name, name: name, artist: artist, playing: playing)
    }

    private func songs(_ rig: AmbientRig) -> [String] { rig.said.filter { $0.icon == .note }.map(\.text) }
    private func musicCards(_ rig: AmbientRig) -> [Card] { rig.cards.filter { $0.id == "music" } }

    // MARK: What a player says

    @Test func aPlayersStateBecomesATrack() {
        #expect(MusicPlayer.spotify.track(state: "Playing", name: "Midnight City", artist: "M83")
                == Track(player: "Spotify", name: "Midnight City", artist: "M83", playing: true))
        #expect(MusicPlayer.music.track(state: "paused", name: "Song", artist: "Band")
                == Track(player: "Music", name: "Song", artist: "Band", playing: false))
        #expect(MusicPlayer.music.track(state: "Stopped", name: "Song", artist: "Band") == nil, "a stopped player has nothing in it")
        #expect(MusicPlayer.spotify.track(state: nil, name: "Song", artist: "Band") == nil)
        #expect(MusicPlayer.spotify.track(state: "Playing", name: "Two\nlines\u{202E}", artist: nil)
                == Track(player: "Spotify", name: "Two lines", artist: "", playing: true), "a title is made one safe line")
        #expect(MusicPlayer.allCases.map(\.bundleID) == ["com.spotify.client", "com.apple.Music"])
    }

    // MARK: The tile

    @Test func theTileFollowsTheSongAndIsSentOnlyWhenItChanges() {
        let rig = rig()
        rig.engine.player(.spotify, track())
        #expect(musicCards(rig) == [Card(id: "music", kind: .music, title: "Midnight City", note: "M83", playing: true, player: "Spotify")])

        rig.engine.player(.spotify, track())
        #expect(musicCards(rig).count == 1, "the same state again changes nothing")

        rig.engine.player(.spotify, track(playing: false))
        #expect(musicCards(rig).last?.playing == false)
        rig.engine.player(.spotify, track("Wait", "M83"))
        #expect(musicCards(rig).last?.title == "Wait")
        #expect(musicCards(rig).count == 3)
        #expect(rig.engine.track == track("Wait", "M83"))

        rig.engine.player(.spotify, nil)
        #expect(rig.outputs.last == .removeCard("music"))
        #expect(rig.engine.track == nil)
    }

    @Test func aTrackWithoutATitleIsNamedAfterItsPlayer() {
        let rig = rig()
        rig.engine.player(.music, track("", "", player: .music))
        #expect(musicCards(rig).first?.title == "Music")
        #expect(musicCards(rig).first?.note == nil)
    }

    @Test func thePlayingPlayerWinsThenSpotify() {
        let rig = rig()
        rig.engine.player(.music, track("Paused in Music", "A", player: .music, playing: false))
        rig.engine.player(.spotify, track("Paused in Spotify", "B", playing: false))
        #expect(rig.engine.track?.name == "Paused in Spotify", "between equals, Spotify")

        rig.engine.player(.music, track("Playing in Music", "A", player: .music))
        #expect(rig.engine.track?.name == "Playing in Music", "a playing one beats a paused one")

        rig.engine.player(.spotify, track("Playing in Spotify", "B"))
        #expect(rig.engine.track?.name == "Playing in Spotify")

        rig.engine.player(.spotify, nil)
        #expect(rig.engine.track?.name == "Playing in Music")
    }

    // MARK: The line

    @Test func aNewSongIsAnnouncedOnce() {
        let rig = rig()
        rig.engine.player(.spotify, track())
        #expect(songs(rig) == ["Midnight City — M83"])
        rig.engine.player(.spotify, track())
        #expect(songs(rig).count == 1)
        rig.engine.player(.spotify, track("Wait", "M83"))
        #expect(songs(rig).count == 2)
    }

    @Test func resumingAfterAPauseAnnouncesAgainButAPausedSongDoesNot() {
        let rig = rig()
        rig.engine.player(.spotify, track(playing: false))
        #expect(songs(rig).isEmpty, "nothing is playing")
        rig.engine.player(.spotify, track())
        rig.engine.player(.spotify, track(playing: false))
        rig.engine.player(.spotify, track())
        #expect(songs(rig).count == 2)
    }

    @Test func theLineIsCutByCharacterAndHasNoDanglingDash() {
        let rig = rig()
        rig.engine.player(.spotify, track("Somewhere Over the Rainbow / What a Wonderful World", "Israel Kamakawiwoʻole"))
        #expect(songs(rig).last?.count == 26)
        #expect(songs(rig).last?.hasSuffix("…") == true)

        rig.engine.player(.spotify, track("Untitled", ""))
        #expect(songs(rig).last == "Untitled", "no artist, no dash")

        // 25 flags and a family: cut between characters, never inside one.
        let flags = String(repeating: "🇺🇦", count: 25) + "👨‍👩‍👧‍👦👨‍👩‍👧‍👦"
        rig.engine.player(.spotify, track(flags, ""))
        #expect(songs(rig).last == String(repeating: "🇺🇦", count: 25) + "…")
    }

    @Test func aSongTheUserJustAskedForIsNotNews() {
        let rig = rig()
        rig.engine.player(.spotify, track())
        rig.engine.musicCommandSent()                     // "next", through Tishka
        rig.advance(0.5)
        rig.engine.player(.spotify, track("Wait", "M83"))
        #expect(songs(rig).count == 1)
        #expect(musicCards(rig).last?.title == "Wait", "the tile still follows")

        rig.advance(200)                                  // the song ends by itself
        rig.engine.player(.spotify, track("Outro", "M83"))
        #expect(songs(rig).count == 2)
    }

    @Test func nobodyIsToldWhileAway() {
        let rig = rig()
        rig.idle = 600
        rig.engine.player(.spotify, track())
        #expect(songs(rig).isEmpty)
        #expect(musicCards(rig).count == 1, "the tile is never stale")
        rig.idle = 0
        rig.engine.player(.spotify, track("Wait", "M83"))
        #expect(songs(rig) == ["Wait — M83"])
    }

    // MARK: The switch

    @Test func switchedOffThereIsNoTileNoLineAndNoMusicMood() {
        let rig = rig()
        rig.engine.player(.spotify, track())
        #expect(rig.engine.mood == .music)
        rig.take()

        rig.engine.settings.music = false
        #expect(rig.outputs == [.removeCard("music")], "the tile goes at once")
        #expect(rig.engine.track == nil)
        #expect(rig.engine.mood == .idle)

        rig.engine.player(.spotify, track("Wait", "M83")) // a notification that was already on its way
        #expect(rig.outputs == [.removeCard("music")])
        #expect(rig.engine.track == nil)
    }

    @Test func aPausedSongIsNotTheMusicMood() {
        let rig = rig()
        rig.engine.player(.spotify, track(playing: false))
        #expect(rig.engine.mood == .idle)
    }

    @Test func commandsNameWhatTheyMean() {
        #expect(MusicCommand.allCases == [.play, .pause, .playPause, .next, .previous])
    }
}
