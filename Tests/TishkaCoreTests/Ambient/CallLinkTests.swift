import Foundation
import Testing
@testable import TishkaCore

@Suite struct CallLinkTests {
    @Test func findsTheLinkInUrlThenLocationThenNotes() {
        #expect(CallLink.find(in: nil, "Room 4", "Join: https://us02web.zoom.us/j/123?pwd=x thanks") == "https://us02web.zoom.us/j/123?pwd=x")
        #expect(CallLink.find(in: "https://meet.google.com/abc-defg-hij") == "https://meet.google.com/abc-defg-hij")
        #expect(CallLink.find(in: "https://meet.google.com/first", "https://zoom.us/j/second", "https://whereby.com/third") == "https://meet.google.com/first")
        #expect(CallLink.find(in: "https://example.com/agenda", "https://zoom.us/j/second") == "https://zoom.us/j/second", "a link that is not a call is passed over")
        #expect(CallLink.find(in: nil, nil, nil) == nil)
        #expect(CallLink.find(in: "", "Room 4", "bring snacks") == nil)
    }

    @Test func onlyHttpsAndOnlyWhenTheHostItselfIsACallService() {
        #expect(CallLink.find(in: "http://zoom.us/j/1") == nil, "plain http is refused")
        #expect(CallLink.find(in: "https://evil.example/zoom.us/j/1") == nil, "the host must follow https://")
        #expect(CallLink.find(in: "https://zoom.us.evil.example/j/1") == nil)
        #expect(CallLink.find(in: "https://notzoom.us/j/1") == nil)
        #expect(CallLink.find(in: "https://zoom.us@evil.example/j/1") == nil)
        #expect(CallLink.find(in: "https://zoom.us") == nil, "a path must follow the host")
        #expect(CallLink.find(in: "https://zoom.us:8443/j/1") == nil)
    }

    @Test func everyListedServiceIsFound() {
        for host in CallLink.hosts {
            #expect(CallLink.find(in: "see https://\(host)/room-1 at ten") == "https://\(host)/room-1")
        }
        #expect(CallLink.find(in: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0?context=%7b%7d")
                == "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0?context=%7b%7d")
        #expect(CallLink.find(in: "https://telemost.yandex.ru/j/12345678901234") == "https://telemost.yandex.ru/j/12345678901234")
    }

    @Test func anyNumberOfSubdomainsAndNoTrailingPunctuation() {
        #expect(CallLink.find(in: "https://acme.my.webex.com/meet/alice") == "https://acme.my.webex.com/meet/alice")
        #expect(CallLink.find(in: "Join (https://zoom.us/j/123).") == "https://zoom.us/j/123")
        #expect(CallLink.find(in: "Link: https://zoom.us/j/123, see you!") == "https://zoom.us/j/123")
        #expect(CallLink.find(in: "<https://zoom.us/j/123>") == "https://zoom.us/j/123")
        #expect(CallLink.find(in: "href=\"https://zoom.us/j/123\"") == "https://zoom.us/j/123")
        #expect(CallLink.find(in: "HTTPS://Zoom.US/j/123") == "HTTPS://Zoom.US/j/123")
    }

    @Test func theHostIsPlainLettersButThePathNeedNotBe() {
        #expect(CallLink.find(in: "https://meet.jit.si/Встреча-команды") == "https://meet.jit.si/Встреча-команды")
        #expect(CallLink.find(in: "https://\u{212A}talk.ru/room") == nil, "a Kelvin sign is not the letter k")
        #expect(CallLink.find(in: "https://zооm.us/j/1") == nil, "Cyrillic о")
        #expect(CallLink.find(in: "https://почта.zoom.us/j/1") == nil)
        #expect(CallLink.find(in: "https://\u{212A}talk.ru/room", "https://ktalk.ru/room") == "https://ktalk.ru/room", "the next text is still searched")
    }

    @Test func aLinkInsideAnotherLinkIsTakenOnItsOwn() {
        // What would be opened is the call link itself, never the address that wraps it.
        #expect(CallLink.find(in: "https://evil.example/?next=https://zoom.us/j/1") == "https://zoom.us/j/1")
    }

    @Test func onlyAnExactCallLinkMayBeOpened() {
        #expect(CallLink.isCallLink("https://zoom.us/j/123"))
        #expect(!CallLink.isCallLink("https://zoom.us/j/123 and more"))
        #expect(!CallLink.isCallLink("https://example.com/"))
        #expect(!CallLink.isCallLink("file:///etc/passwd"))
        #expect(!CallLink.isCallLink(""))
    }
}
