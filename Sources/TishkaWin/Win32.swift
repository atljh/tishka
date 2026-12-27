#if os(Windows)
import Foundation
import WinSDK

// The few words of Win32 that do not reach Swift by themselves, for they are casts or macros in its headers.

let topmost = HWND(bitPattern: -1)
@MainActor func cursor(_ id: Int) -> HCURSOR? { LoadCursorW(nil, UnsafePointer<WCHAR>(bitPattern: UInt(id))) }

extension String {
    /// As Windows takes its strings.
    func wide<Result>(_ body: (UnsafePointer<WCHAR>) throws -> Result) rethrows -> Result { try withCString(encodedAs: UTF16.self, body) }

    /// Written into a field of a fixed length, cut where it does not fit.
    func copy<Field>(into field: inout Field) {
        withUnsafeMutableBytes(of: &field) { bytes in
            let room = bytes.bindMemory(to: WCHAR.self)
            var units = Array(utf16.prefix(room.count - 1))
            if let last = units.last, UTF16.isLeadSurrogate(last) { units.removeLast() }
            for (index, unit) in units.enumerated() { room[index] = unit }
            room[units.count] = 0
        }
    }
}

func low(_ value: LPARAM) -> Int32 { Int32(Int16(truncatingIfNeeded: value)) }
func high(_ value: LPARAM) -> Int32 { Int32(Int16(truncatingIfNeeded: value >> 16)) }

/// How many dots an inch has on that display: 96 at 100 %.
func dpi(of monitor: HMONITOR) -> UINT {
    // Looked up by name: its header is not in Swift's `WinSDK`.
    typealias Ask = @convention(c) (HMONITOR, Int32, UnsafeMutablePointer<UINT>, UnsafeMutablePointer<UINT>) -> HRESULT
    var across: UINT = 96, down: UINT = 96
    if let library = "shcore.dll".wide({ LoadLibraryW($0) }), let found = GetProcAddress(library, "GetDpiForMonitor") {
        _ = unsafeBitCast(found, to: Ask.self)(monitor, 0, &across, &down)   // 0: MDT_EFFECTIVE_DPI
    }
    return across
}

/// A picture in memory that Windows can draw on and show: 32 bits a pixel, the top row first.
final class Bitmap {
    let context: HDC, width: Int, height: Int
    private var handle: HBITMAP?
    private let before: HGDIOBJ?
    let pixels: UnsafeMutableBufferPointer<UInt32>

    init?(width: Int, height: Int) {
        guard width > 0, height > 0, let context = CreateCompatibleDC(nil) else { return nil }
        var info = BITMAPINFO(), bits: UnsafeMutableRawPointer?
        info.bmiHeader.biSize = DWORD(MemoryLayout<BITMAPINFOHEADER>.size)
        info.bmiHeader.biWidth = LONG(width)
        info.bmiHeader.biHeight = -LONG(height)
        info.bmiHeader.biPlanes = 1
        info.bmiHeader.biBitCount = 32
        guard let handle = CreateDIBSection(context, &info, UINT(DIB_RGB_COLORS), &bits, nil, 0), let bits else { DeleteDC(context); return nil }
        self.context = context; self.handle = handle; self.width = width; self.height = height
        before = SelectObject(context, handle)
        pixels = UnsafeMutableBufferPointer(start: bits.bindMemory(to: UInt32.self, capacity: width * height), count: width * height)
    }

    /// The bitmap itself, no longer to be drawn on here. Whoever takes it deletes it.
    func takeHandle() -> HBITMAP? {
        SelectObject(context, before)
        defer { handle = nil }
        return handle
    }

    deinit {
        SelectObject(context, before)
        if let handle { DeleteObject(handle) }
        DeleteDC(context)
    }
}
#endif
