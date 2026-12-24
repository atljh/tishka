import AppKit
import CoreServices
import Testing
import TishkaCore
@testable import TishkaKit

/// The events are built and looked at here. None is ever sent.
@Suite struct PlayerLinkTests {
    init() { _ = AmbientSandbox.home }

    private let code = PlayerLink.code

    @Test func fourLettersMakeACode() {
        #expect(code("pPlS") == 0x7050_6C53)
        #expect(code("core") == AEEventClass(kAECoreSuite))
        #expect(code("getd") == AEEventID(kAEGetData))
        #expect(code("prop") == typeProperty)
    }

    @Test func everyCommandIsTheWordThePlayersOwnDictionaryHasForIt() {
        // Music's dictionary (com.apple.Music.sdef): hookPlay, hookPaus, hookPlPs, hookNext, hookPrev.
        // Spotify's has the same five under its own suite, spfy.
        let words: [MusicCommand: String] = [.play: "Play", .pause: "Paus", .playPause: "PlPs", .next: "Next", .previous: "Prev"]
        for player in MusicPlayer.allCases {
            for command in MusicCommand.allCases {
                let event = PlayerLink.event(command, for: player, to: getpid())
                #expect(event.eventClass == code(player == .spotify ? "spfy" : "hook"))
                #expect(event.eventID == code(words[command]!))
                #expect(event.paramDescriptor(forKeyword: keyDirectObject) == nil, "a command carries nothing")
            }
        }
        #expect(PlayerLink.event(.play, for: .music, to: 1).eventID != PlayerLink.event(.pause, for: .music, to: 1).eventID, "play never pauses")
    }

    @Test func anEventGoesToTheRunningProcessSoNothingIsEverLaunched() throws {
        let event = PlayerLink.event(.pause, for: .spotify, to: 4321)
        let target = try #require(event.attributeDescriptor(forKeyword: keyAddressAttr))
        #expect(target.descriptorType == typeKernelProcessID)
        #expect(target.data.withUnsafeBytes { $0.loadUnaligned(as: pid_t.self) } == 4321)
    }

    @Test func aPropertyIsAskedForAsAppleScriptWouldAsk() throws {
        // `get player state`
        let state = PlayerLink.property("pPlS")
        #expect(state.descriptorType == typeObjectSpecifier)
        #expect(state.forKeyword(AEKeyword(keyAEDesiredClass))?.typeCodeValue == typeProperty)
        #expect(state.forKeyword(AEKeyword(keyAEKeyForm))?.enumCodeValue == OSType(formPropertyID))
        #expect(state.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == code("pPlS"))
        #expect(state.forKeyword(AEKeyword(keyAEContainer))?.descriptorType == typeNull, "of the application itself")

        // `get name of current track`
        let name = PlayerLink.property("pnam", of: PlayerLink.property("pTrk"))
        let container = try #require(name.forKeyword(AEKeyword(keyAEContainer)))
        #expect(container.descriptorType == typeObjectSpecifier)
        #expect(container.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == code("pTrk"))
        #expect(name.forKeyword(AEKeyword(keyAEKeyData))?.typeCodeValue == code("pnam"))

        let get = PlayerLink.get(name, from: getpid())
        #expect(get.eventClass == code("core") && get.eventID == code("getd"))
        #expect(get.paramDescriptor(forKeyword: keyDirectObject)?.descriptorType == typeObjectSpecifier)
        #expect("\(get)".contains("'core'\\'getd'{ '----':'obj '{ 'want':'prop', 'from':'obj '{ 'want':'prop', 'from':null(), 'form':'prop', 'seld':'pTrk' }, 'form':'prop', 'seld':'pnam' } }"),
                "\(get)")
    }

    @Test func onlyPlayingAndPausedAreStatesWithATrack() {
        #expect(PlayerLink.stateWords == [code("kPSP"): "playing", code("kPSp"): "paused"])
        #expect(PlayerLink.stateWords[code("kPSS")] == nil, "stopped")
        #expect(PlayerLink.stateWords[code("kPSF")] == nil, "fast forwarding")
        for word in PlayerLink.stateWords.values {
            #expect(MusicPlayer.music.track(state: word, name: "Song", artist: "Band") != nil)
        }
    }

    @Test func outsideTheAppBundleNoAppleEventIsEverSent() async throws {
        // The test runner has no usage text for Apple events, as any binary outside the packaged app.
        try #require(!PlayerLink.allowed)
        #expect(PlayerLink.usageKey == "NSAppleEventsUsageDescription")
        #expect(await PlayerLink.read(.spotify, in: getpid(), asking: true) == nil)
        #expect(await PlayerLink.read(.music, in: getpid(), asking: false) == nil)
        #expect(await PlayerLink.send(.pause, to: .music, in: getpid()) == false)
    }

    @Test @MainActor func aPlayerThatIsNotRunningHasNoProcess() {
        for player in MusicPlayer.allCases {
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: player.bundleID).isEmpty
            #expect((PlayerLink.process(of: player) != nil) == running)
        }
    }
}
