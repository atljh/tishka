import Foundation
import Testing
@testable import TishkaCore

/// What he says when he cannot listen or type.
@Suite struct VoiceProblemTests {
    static let everyProblem: [VoiceProblem] = [
        .needsAppBundle, .microphone, .noMicrophone, .lidShut, .speechRecognition, .accessibility, .secureInput, .anotherApp,
        .languageUnavailable("ru-RU"), .languagePreparing("en-US"), .failed,
    ]

    /// A place that has another name in the menu than in the notice is not found.
    static func namesTheMenusRows() -> Bool {
        let menu = buildMenu(MenuState()).first { $0.children.contains { $0.action == .allow(.microphone) } }
        guard let menu else { return false }
        return [(VoiceProblem.microphone, Permission.microphone), (.speechRecognition, .speech), (.accessibility, .accessibility)].allSatisfy { problem, permission in
            guard let row = menu.children.first(where: { $0.action == .allow(permission) }) else { return false }
            return problem.notice.contains("\(menu.label) › \(row.label).")
        }
    }

    @Test func theyNameThePlacesAsTheMenuDoes() {
        #expect(Self.namesTheMenusRows())
        // One line beside the notch, cut from the end: what matters comes first.
        #expect(VoiceProblem.anotherApp.notice.hasPrefix("On the clipboard"))
        #expect(VoiceProblem.anotherApp.notice.count <= Island.Text.line)
    }

    #if compiler(>=6.2)   // a test in a process of its own needs Swift 6.2
    @Test func soTheyDoInRussian() async {
        // In a process of its own: the language is one global, and other tests are running beside this one.
        await #expect(processExitsWith: .success) {
            L10n.language = .ru
            #expect(VoiceProblemTests.namesTheMenusRows())
            for problem in VoiceProblemTests.everyProblem {
                let notice = problem.notice
                #expect(notice.contains { ("а"..."я").contains($0) }, "\(notice) is not in Russian")
                #expect(!notice.contains("—"))
            }
            #expect(VoiceProblem.anotherApp.notice.count <= Island.Text.line)
        }
    }
    #endif
}
