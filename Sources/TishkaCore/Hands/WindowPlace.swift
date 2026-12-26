import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Where on its screen a window goes.
public enum WindowPlace: Sendable, Equatable {
    case left, right, top, bottom, full, center

    /// By the word for it, in whatever form: "left", «слева», «в правую».
    init?(said word: String) {
        let ways: [(WindowPlace, [String])] = [(.left, ["left", "лев"]), (.right, ["right", "прав"]), (.top, ["top", "верх"]), (.bottom, ["bottom", "низ", "ниж"])]
        guard let way = ways.first(where: { $0.1.contains { word.lowercased().contains($0) } }) else { return nil }
        self = way.0
    }

    /// - Parameter window: as it stands now. In the middle it keeps its size.
    public func frame(of window: CGRect, in screen: CGRect) -> CGRect {
        let half = CGSize(width: (screen.width / 2).rounded(), height: (screen.height / 2).rounded())
        switch self {
        case .left: return CGRect(x: screen.minX, y: screen.minY, width: half.width, height: screen.height)
        case .right: return CGRect(x: screen.minX + half.width, y: screen.minY, width: screen.width - half.width, height: screen.height)
        case .top: return CGRect(x: screen.minX, y: screen.minY, width: screen.width, height: half.height)
        case .bottom: return CGRect(x: screen.minX, y: screen.minY + half.height, width: screen.width, height: screen.height - half.height)
        case .full: return screen
        case .center:
            let size = CGSize(width: min(window.width, screen.width), height: min(window.height, screen.height))
            return CGRect(x: (screen.midX - size.width / 2).rounded(), y: (screen.midY - size.height / 2).rounded(), width: size.width, height: size.height)
        }
    }
}
