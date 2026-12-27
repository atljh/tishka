#if os(Windows)
import Foundation
import TishkaCore
import WinSDK

/// Puts the island on the screen, at the middle of its top edge, and keeps it in step with `Island.snapshot`.
///
/// The window is a picture with a see-through ground, as big as the shape is at the moment: a click beside the island reaches
/// whatever is under it. It never takes the keyboard. While nothing moves nothing is drawn: then there is one timer, set to the
/// moment he moves again, or none.
@MainActor final class IslandWindow {
    private let island: Island, settings: SettingsStore
    private let letters = Letters()
    private let painter: IslandPainter
    private var window: HWND?
    private static let beat: UINT_PTR = 1, rest: UINT_PTR = 2
    private static var one: IslandWindow?

    private var scale = 1.0
    /// The middle of the display's top edge, and the display's size, in pixels.
    private var place = POINT(), display = CGSize.zero
    private var picture: IslandPicture?
    private var move: IslandMove?
    private var trail: MascotTrail?
    private var pointer: CGPoint?
    private var target: IslandPicture.Target?, pressed: IslandPicture.Target?
    private var beating = false
    /// What is on the screen now, in points.
    private var now = CGSize.zero
    private(set) var isVisible = false

    init(island: Island, settings: SettingsStore) {
        self.island = island; self.settings = settings
        painter = IslandPainter(letters: letters)
        Self.one = self
        var kind = WNDCLASSEXW()
        kind.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        kind.hInstance = GetModuleHandleW(nil)
        kind.hCursor = cursor(32512)   // IDC_ARROW
        kind.lpfnWndProc = { window, message, w, l in
            MainActor.assumeIsolated { IslandWindow.one?.hears(message, w, l) } ?? DefWindowProcW(window, message, w, l)
        }
        "TishkaIsland".wide { name in
            kind.lpszClassName = name
            RegisterClassExW(&kind)
            let style = DWORD(WS_EX_LAYERED) | DWORD(WS_EX_TOPMOST) | DWORD(WS_EX_TOOLWINDOW) | DWORD(WS_EX_NOACTIVATE)
            window = AppInfo.name.wide {
                CreateWindowExW(style, name, $0, DWORD(bitPattern: Int32(bitPattern: WS_POPUP)), 0, 0, 1, 1, nil, nil, kind.hInstance, nil)
            }
        }
    }

    // MARK: Where

    /// Finds its place, at the start and whenever the display, its scale or its taskbar may have changed.
    func settle() {
        var info = MONITORINFO()
        info.cbSize = DWORD(MemoryLayout<MONITORINFO>.size)
        guard let monitor = MonitorFromPoint(POINT(x: 0, y: 0), DWORD(MONITOR_DEFAULTTOPRIMARY)), GetMonitorInfoW(monitor, &info) else { return }
        // The top of what the taskbar leaves free: it can be up there.
        let next = POINT(x: (info.rcMonitor.left + info.rcMonitor.right) / 2, y: info.rcWork.top)
        let moved = next.x != place.x || next.y != place.y
        if moved {
            place = next
            SetWindowPos(window, nil, next.x, next.y, 0, 0, UINT(SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE))
        }
        // Of the display: a window that lives through a change of the scale may go on telling the old one.
        let dots = max(1, Double(dpi(of: monitor)) / 96)
        let size = CGSize(width: Double(info.rcMonitor.right - info.rcMonitor.left) / dots, height: Double(info.rcWork.bottom - info.rcWork.top) / dots)
        guard moved || dots != scale || size != display || picture == nil else { return }   // Windows tells of every setting there is
        scale = dots
        letters.scale = dots
        display = size
        Log.info("display: \(Int(size.width)) × \(Int(size.height)) points at \(Int((dots * 100).rounded())) %")
        move = nil
        picture = nil
        update()
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        update()
        ShowWindow(window, SW_SHOWNOACTIVATE)
    }

    func hide() {
        isVisible = false
        ShowWindow(window, SW_HIDE)
        rest(for: .infinity)
        if pointer != nil { leave() }
    }

    // MARK: What

    private var look: MascotLook { settings.value.look }
    private var isStill: Bool {
        var animated: WindowsBool = true
        SystemParametersInfoW(UINT(SPI_GETCLIENTAREAANIMATION), 0, &animated, 0)
        return !animated.boolValue
    }

    /// The island has something else to show, or the same in another look or language.
    func update() {
        let snapshot = island.snapshot, since = snapshot.moodSince.timeIntervalSinceReferenceDate
        var trail = trail ?? MascotTrail(mood: snapshot.previousMood, at: since)
        trail.note(mood: snapshot.mood, since: since, stirred: island.stirredAt.timeIntervalSinceReferenceDate)
        self.trail = trail
        func lay(_ target: IslandPicture.Target?) -> IslandPicture {
            IslandPicture(snapshot, aspect: look.form.aspect, pointer: target, letters: letters, widest: Double(display.width) - 40, tallest: Double(display.height) - 40)
        }
        var next = lay(target)
        // The rows may have moved under a pointer that rests.
        if let point = pointer.map({ self.point($0, on: next) }), next.target(at: point) != target {
            target = next.target(at: point)
            next = lay(target)
        }
        if let old = picture, old.size != next.size, isVisible, !settings.value.reducesMotion(system: isStill) {
            let radius = move?.at(Date()).radius ?? old.cornerRadius
            move = IslandMove(from: now, to: next.size, fromRadius: radius, toRadius: next.cornerRadius, began: Date())
            // Another window may have put itself above since.
            if next.size.height > old.size.height { SetWindowPos(window, topmost, 0, 0, 0, 0, UINT(SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)) }
        } else if picture?.size != next.size {
            move = nil
        }
        picture = next
        if isVisible { draw() }
    }

    private func draw() {
        guard let picture, let trail else { return }
        let time = Date(), moment = move?.at(time), values = settings.value, still = isStill
        if moment?.over == true { move = nil }
        let size = moment.map(\.size) ?? picture.size
        let frame = trail.frame(at: time.timeIntervalSinceReferenceDate, reducedMotion: values.reducesMotion(system: still), lively: values.isLively(system: still), look: look)
        let made = painter.frame(picture, size: size, radius: moment?.radius, shown: moment?.shown ?? 1,
                                 mascot: Mascot.draw(frame, size: Double(picture.face.height)), face: picture.face, scale: scale)
        put(made)
        now = size
        rest(for: move == nil ? Mascot.stillFor(frame) : 0)
    }

    private func put(_ frame: (width: Int, height: Int, pixels: [UInt32])) {
        guard let sheet = Bitmap(width: frame.width, height: frame.height) else { return }
        _ = sheet.pixels.update(from: frame.pixels)
        var at = POINT(x: place.x - LONG(frame.width / 2), y: place.y), size = SIZE(cx: LONG(frame.width), cy: LONG(frame.height)), zero = POINT()
        var blend = BLENDFUNCTION(BlendOp: BYTE(AC_SRC_OVER), BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: BYTE(AC_SRC_ALPHA))
        UpdateLayeredWindow(window, nil, &at, &size, sheet.context, &zero, 0, &blend, DWORD(ULW_ALPHA))
    }

    /// 0: the next picture is due on the next beat.
    private func rest(for time: TimeInterval) {
        let moves = time < 0.034
        if moves != beating {
            beating = moves
            if moves { SetTimer(window, Self.beat, 16, nil) } else { KillTimer(window, Self.beat) }
        }
        if !moves, time.isFinite { SetTimer(window, Self.rest, UINT(min(time * 1000, 86_400_000)), nil) } else { KillTimer(window, Self.rest) }
    }

    // MARK: The pointer

    /// Where a point of the window is on a picture that may be wider or narrower than the shape is by now.
    private func point(_ pixel: CGPoint, on picture: IslandPicture) -> CGPoint {
        CGPoint(x: Double(pixel.x) / scale + Double(picture.size.width - now.width) / 2, y: Double(pixel.y) / scale)
    }

    private func leave() {
        pointer = nil
        target = nil
        pressed = nil
        island.handle(.hover(false))
        update()
    }

    private func hears(_ message: UINT, _ w: WPARAM, _ l: LPARAM) -> LRESULT? {
        switch message {
        case UINT(WM_TIMER):
            if w == Self.rest { KillTimer(window, Self.rest) }
            if isVisible { draw() }
        case UINT(WM_MOUSEMOVE):
            let first = pointer == nil
            pointer = CGPoint(x: Double(low(l)), y: Double(high(l)))
            if first {
                var watch = TRACKMOUSEEVENT(cbSize: DWORD(MemoryLayout<TRACKMOUSEEVENT>.size), dwFlags: DWORD(TME_LEAVE), hwndTrack: window, dwHoverTime: 0)
                TrackMouseEvent(&watch)
                island.handle(.hover(true))
            }
            if let picture, let pointer, picture.target(at: point(pointer, on: picture)) != target { update() }
        case UINT(WM_MOUSELEAVE): leave()
        case UINT(WM_LBUTTONDOWN): pressed = target
        case UINT(WM_LBUTTONUP):
            if let target, target == pressed { island.handle(target.action) }
            pressed = nil
        case UINT(WM_RBUTTONUP): island.handle(.menu)
        case UINT(WM_SETCURSOR): SetCursor(cursor(target == nil ? 32512 : 32649))   // IDC_ARROW, IDC_HAND
        case UINT(WM_MOUSEACTIVATE): return LRESULT(MA_NOACTIVATE)
        case UINT(WM_DPICHANGED): settle()
        default: return nil
        }
        return 0
    }
}
#endif
