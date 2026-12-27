#if os(Windows)
import Foundation
import TishkaCore
import WinSDK

/// The island's letters by GDI, in the system's own font. What a font lacks, another symbol or script, GDI finds in the others.
@MainActor final class Letters: IslandLetters {
    /// Pixels for a point: letters are measured as they will be drawn.
    var scale = 1.0
    private var fonts: [String: HFONT] = [:]
    private let paper = CreateCompatibleDC(nil)

    private func font(_ font: IslandFont, _ scale: Double) -> HFONT? {
        let height = Int32((font.size * scale).rounded()), key = "\(height) \(font.weight)"
        if let made = fonts[key] { return made }
        let made = (font.weight == .semibold ? "Segoe UI Semibold" : "Segoe UI").wide {
            CreateFontW(-height, 0, 0, 0, Int32(font.weight == .semibold ? 600 : 400), 0, 0, 0, DWORD(DEFAULT_CHARSET), DWORD(OUT_DEFAULT_PRECIS),
                        DWORD(CLIP_DEFAULT_PRECIS), DWORD(ANTIALIASED_QUALITY), DWORD(DEFAULT_PITCH), $0)
        }
        fonts[key] = made
        return made
    }

    private static func format(_ lines: Int) -> UINT {
        UINT(DT_NOPREFIX) | (lines == 1 ? UINT(DT_SINGLELINE) : UINT(DT_WORDBREAK | DT_EDITCONTROL))
    }

    func size(of text: String, _ font: IslandFont, width: Double, lines: Int) -> CGSize {
        guard !text.isEmpty, width > 0 else { return .zero }
        let before = SelectObject(paper, self.font(font, scale))
        defer { SelectObject(paper, before) }
        var metrics = TEXTMETRICW(), box = RECT(left: 0, top: 0, right: LONG(width * scale), bottom: 0)
        GetTextMetricsW(paper, &metrics)
        _ = text.wide { DrawTextW(paper, $0, -1, &box, Self.format(lines) | UINT(DT_CALCRECT)) }
        let height = min(Int(box.bottom), Int(metrics.tmHeight) * lines)
        return CGSize(width: min((Double(box.right) / scale + 0.5).rounded(.up), width), height: Double(height) / scale)
    }

    /// GDI knows no transparency: white letters on black say how much of each pixel they cover.
    func mask(of text: String, _ font: IslandFont, width: Int, height: Int, scale: Double, lines: Int) -> [UInt8]? {
        guard let sheet = Bitmap(width: width, height: height) else { return nil }
        let before = SelectObject(sheet.context, self.font(font, scale))
        defer { SelectObject(sheet.context, before) }
        SetTextColor(sheet.context, 0xFF_FFFF)
        SetBkColor(sheet.context, 0)
        SetBkMode(sheet.context, Int32(TRANSPARENT))
        var box = RECT(left: 0, top: 0, right: LONG(width), bottom: LONG(height))
        _ = text.wide { DrawTextW(sheet.context, $0, -1, &box, Self.format(lines) | UINT(DT_END_ELLIPSIS)) }
        GdiFlush()
        return sheet.pixels.map { UInt8(truncatingIfNeeded: $0 >> 8) }
    }
}
#endif
