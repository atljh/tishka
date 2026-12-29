import Foundation
import Testing
@testable import TishkaCore

/// Every letter as wide as half its size: enough to lay out by.
@MainActor private final class Blocks: IslandLetters {
    var drawn = 0
    func size(of text: String, _ font: IslandFont, width: Double, lines: Int) -> CGSize {
        let whole = Double(text.count) * font.size / 2, rows = min(Double(lines), (whole / max(width, 1)).rounded(.up))
        return CGSize(width: min(whole, width), height: rows * font.size * 1.25)
    }
    func mask(of text: String, _ font: IslandFont, width: Int, height: Int, scale: Double, lines: Int) -> [UInt8]? {
        drawn += 1
        return [UInt8](repeating: 255, count: width * height)
    }
}

@MainActor struct IslandPictureTests {
    private let letters = Blocks()
    private func picture(_ rig: IslandRig, _ pointer: IslandPicture.Target? = nil, tallest: Double = 4000) -> IslandPicture {
        IslandPicture(rig.snapshot, pointer: pointer, letters: letters, tallest: tallest)
    }
    private func middle(_ box: CGRect) -> CGPoint { CGPoint(x: box.midX, y: box.midY) }

    @Test func atRestThereIsOnlyHim() {
        let picture = picture(IslandRig())
        #expect(picture.size.height == IslandPicture.bar && picture.size.width < 60)
        #expect(abs(picture.face.midX - picture.size.width / 2) <= 1, "he stands in the middle")
        #expect(picture.words.isEmpty && picture.target(at: middle(picture.face)) == nil)
    }

    @Test func aClickAnywhereOnTheCardOpensTheSession() throws {
        let rig = IslandRig()
        rig.post(.session("api", .needsYou, "needs your OK"))
        let picture = picture(rig)
        #expect(rig.snapshot.question != nil && picture.asking)
        #expect(picture.target(at: middle(picture.face)) == .question)
        rig.handle(try #require(picture.target(at: middle(picture.face))).action)
        #expect(rig.take().contains(.focusSession("api", app: nil)))
    }

    @Test func aRowIsOpenedAndItsCrossTakesItAway() throws {
        let rig = IslandRig()
        rig.post(.session("api", .working))
        rig.post(.session("web", .working))
        rig.unfold()
        rig.pass(1)
        let plain = picture(rig), id = "web"
        let row = try #require(plain.spots.first { $0.target == .tile(id) }?.box)
        #expect(plain.target(at: middle(row)) == .tile(id))
        #expect(!plain.spots.contains { $0.target == .dismiss(id) }, "nothing to press by mistake")

        let pointed = picture(rig, .tile(id)), cross = try #require(pointed.spots.first { $0.target == .dismiss(id) }?.box)
        #expect(pointed.target(at: middle(cross)) == .dismiss(id), "the cross lies on the row")
        #expect(picture(rig, .dismiss(id)) == pointed, "and stays while the pointer is on it")

        let others = try #require(plain.spots.first { $0.target == .tile(SessionID.others) }?.box)
        rig.handle(try #require(plain.target(at: middle(others))).action)
        #expect(rig.snapshot.tiles.map(\.id) == [SessionID.others], "a click on their row folds them again")
    }

    @Test func everythingStaysOnTheIsland() {
        let rig = IslandRig()
        for number in 0..<30 { rig.post(.session("project-with-a-long-name-\(number)", .working, String(repeating: "word ", count: 60))) }
        rig.unfold()
        rig.pass(1)
        let low = picture(rig, tallest: 300)
        #expect(low.size.height <= 300)
        for picture in [picture(rig), low] {
            for box in picture.words.map(\.box) + picture.spots.map(\.box) {
                #expect(box.minX >= IslandPicture.flare && box.maxX <= picture.size.width - IslandPicture.flare && box.minY >= 0 && box.maxY <= picture.size.height)
            }
        }
    }

    @Test func aFrameIsTheShapeAndWhatDoesNotChangeIsPaintedOnce() {
        let rig = IslandRig(), painter = IslandPainter(letters: letters)
        rig.post(.session("api", .needsYou, "needs your OK"))
        let picture = picture(rig)
        func frame(_ size: CGSize, shown: Double = 1) -> (width: Int, height: Int, pixels: [UInt32]) {
            painter.frame(picture, size: size, shown: shown, mascot: VectorCanvas(), face: picture.face, scale: 2)
        }
        let whole = frame(picture.size), drawn = letters.drawn
        #expect(whole.width == Int(picture.size.width * 2) && whole.pixels.count == whole.width * whole.height && drawn > 0)
        #expect(whole.pixels[(whole.height - 1) * whole.width] == 0, "beside the round corner one sees through")
        #expect(whole.pixels[whole.height / 2 * whole.width + whole.width / 2] >> 24 == 255)

        let hidden = frame(CGSize(width: 100, height: 28), shown: 0)
        #expect(hidden.width == 200 && hidden.pixels.allSatisfy { $0 & 0xFF_FFFF == 0 }, "black until it fades in")
        #expect(letters.drawn == drawn)
    }

    @Test func theShapeMovesFromOneSizeToTheOther() {
        let start = IslandRig.start
        let move = IslandMove(from: CGSize(width: 100, height: 28), to: CGSize(width: 420, height: 200), fromRadius: 12, toRadius: 24, began: start)
        let moments = stride(from: 0.0, through: 0.5, by: 0.05).map { move.at(start.addingTimeInterval($0)) }
        #expect(moments.first?.size == move.from && moments.first?.shown == 0)
        #expect(moments.last?.size == move.to && moments.last?.shown == 1 && moments.last?.over == true)
        #expect(zip(moments, moments.dropFirst()).allSatisfy { $0.size.width <= $1.size.width && $0.shown <= $1.shown })
        #expect(move.at(start.addingTimeInterval(-5)).size == move.from, "a clock set back")
    }

    @Test func aChimeIsAWaveFile() {
        for chime in Chime.allCases {
            let file = ChimeSynth.wave(chime), count = ChimeSynth.samples(chime).count
            #expect(file.count == 44 + 2 * count && Array(file.prefix(4)) == Array("RIFF".utf8))
            let length = file[4..<8].reversed().reduce(0) { (sum: Int, byte: UInt8) in sum * 256 + Int(byte) }
            #expect(length == file.count - 8)
        }
    }
}
