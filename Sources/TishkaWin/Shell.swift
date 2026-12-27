#if os(Windows)
import Foundation
import TishkaCore
import WinSDK

/// A window nobody sees: Windows speaks to a program through one. Its icon beside the clock, the clock itself, sleep and
/// waking, and whatever another thread has to say to the main one arrive here.
@MainActor final class Shell {
    static let className = "TishkaShell"
    /// Another copy was started: the user is looking for him.
    static let calling = UINT(WM_APP) + 3
    private static let work = UINT(WM_APP) + 1, icon = UINT(WM_APP) + 2
    private static let alarm: UINT_PTR = 1

    var onAlarm: () -> Void = {}
    /// The clock was set, or the computer woke up.
    var onClock: () -> Void = {}
    /// The display changed.
    var onDisplay: () -> Void = {}
    var onMenu: () -> Void = {}
    var onChoice: (MenuAction) -> Void = { _ in }
    var onCalled: () -> Void = {}
    var onEnd: () -> Void = {}

    private(set) var window: HWND?
    private var tray = NOTIFYICONDATAW()
    /// The taskbar has been started anew and has forgotten all icons.
    private let reborn = "TaskbarCreated".wide { RegisterWindowMessageW($0) }
    /// What the rows of the menu on show do, by their numbers less one.
    private var actions: [MenuAction] = []
    private static var one: Shell?

    init() {
        Self.one = self
        var kind = WNDCLASSEXW()
        kind.cbSize = UINT(MemoryLayout<WNDCLASSEXW>.size)
        kind.hInstance = GetModuleHandleW(nil)
        kind.lpfnWndProc = { window, message, w, l in
            MainActor.assumeIsolated { Shell.one?.hears(message, w, l) } ?? DefWindowProcW(window, message, w, l)
        }
        Self.className.wide { name in
            kind.lpszClassName = name
            RegisterClassExW(&kind)
            window = CreateWindowExW(DWORD(WS_EX_TOOLWINDOW), name, name, DWORD(bitPattern: Int32(bitPattern: WS_POPUP)), 0, 0, 0, 0, nil, nil, kind.hInstance, nil)
        }
        Mailbox.window = window
    }

    private func hears(_ message: UINT, _ w: WPARAM, _ l: LPARAM) -> LRESULT? {
        switch message {
        case Self.work: Mailbox.empty()
        case Self.icon: if [UINT(WM_LBUTTONUP), UINT(WM_RBUTTONUP)].contains(UINT(truncatingIfNeeded: l)) { onMenu() }
        case Self.calling: onCalled()
        case UINT(WM_COMMAND):
            let row = Int(w & 0xFFFF) - 1
            if actions.indices.contains(row) { onChoice(actions[row]) }
        case UINT(WM_TIMER):
            KillTimer(window, Self.alarm)
            onAlarm()
        case UINT(WM_TIMECHANGE): onClock()
        case UINT(WM_POWERBROADCAST):
            if w == WPARAM(PBT_APMRESUMEAUTOMATIC) { onClock() }
            return 1
        case UINT(WM_DISPLAYCHANGE), UINT(WM_SETTINGCHANGE): onDisplay()
        case UINT(WM_ENDSESSION): if w != 0 { onEnd() }
        case reborn where reborn != 0: Shell_NotifyIconW(DWORD(NIM_ADD), &tray)
        default: return nil
        }
        return 0
    }

    // MARK: The clock

    /// Rings once, `onAlarm`, at that moment. nil: never.
    func wake(at date: Date?) {
        guard let date else { KillTimer(window, Self.alarm); return }
        // A hair late rather than a hair early: early would only set it again. A day at most; whoever is woken looks at the clock.
        SetTimer(window, Self.alarm, UINT(min(max(date.timeIntervalSinceNow * 1000 + 5, 10), 86_400_000)), nil)
    }

    // MARK: The icon

    func showIcon(_ image: HICON?) {
        let old = tray.hIcon, first = tray.cbSize == 0
        tray.cbSize = DWORD(MemoryLayout<NOTIFYICONDATAW>.size)
        tray.hWnd = window
        tray.uID = 1
        tray.uFlags = UINT(NIF_MESSAGE | NIF_ICON | NIF_TIP)
        tray.uCallbackMessage = Self.icon
        tray.hIcon = image
        AppInfo.name.copy(into: &tray.szTip)
        Shell_NotifyIconW(DWORD(first ? NIM_ADD : NIM_MODIFY), &tray)
        if let old { DestroyIcon(old) }
    }

    func removeIcon() { Shell_NotifyIconW(DWORD(NIM_DELETE), &tray) }

    // MARK: The menu

    /// Shows the menu at the pointer. The windows and the clock go on meanwhile; the choice arrives at `onChoice`.
    func show(_ items: [MenuItem]) {
        actions = []
        func fill(_ items: [MenuItem]) -> HMENU? {
            let menu = CreatePopupMenu()
            for item in items {
                if item.isSeparator { AppendMenuW(menu, UINT(MF_SEPARATOR), 0, nil); continue }
                var flags = UINT(MF_STRING), id: UINT_PTR = 0
                if item.checked { flags |= UINT(MF_CHECKED) }
                if !item.enabled { flags |= UINT(MF_GRAYED) }
                if !item.children.isEmpty, let inner = fill(item.children) {
                    flags |= UINT(MF_POPUP)
                    id = UINT_PTR(UInt(bitPattern: inner))
                } else if let action = item.action {
                    actions.append(action)
                    id = UINT_PTR(actions.count)
                }
                // An & would underline the letter after it, and what follows a tab stands at the right edge.
                let label = [item.label, item.sublabel].compactMap { $0?.replacingOccurrences(of: "&", with: "&&").replacingOccurrences(of: "\t", with: " ") }
                _ = label.joined(separator: "\t").wide { AppendMenuW(menu, flags, id, $0) }
            }
            return menu
        }
        guard let menu = fill(items) else { return }
        defer { DestroyMenu(menu) }
        var pointer = POINT()
        GetCursorPos(&pointer)
        SetForegroundWindow(window)   // or a click elsewhere would not close it
        TrackPopupMenu(menu, UINT(TPM_RIGHTBUTTON), pointer.x, pointer.y, 0, window, nil)
        PostMessageW(window, UINT(WM_NULL), 0, 0)   // or the next one would close at once
    }

    /// Lives until `leave`.
    func run() {
        var message = MSG()
        while GetMessageW(&message, nil, 0, 0) {
            TranslateMessage(&message)
            DispatchMessageW(&message)
        }
    }

    func leave() { PostQuitMessage(0) }
}

/// Work for the main thread from any other. Not through `DispatchQueue.main`: nobody serves that one here, the thread waits for
/// Windows' messages, in a menu too. So the work is announced by a message.
enum Mailbox {
    nonisolated(unsafe) fileprivate static var window: HWND?
    nonisolated(unsafe) private static var waiting: [@MainActor () -> Void] = []
    private static let lock = NSLock()

    static func post(_ work: @escaping @MainActor () -> Void) {
        lock.withLock { waiting.append(work) }
        PostMessageW(window, UINT(WM_APP) + 1, 0, 0)
    }

    @MainActor fileprivate static func empty() {
        let now = lock.withLock { () -> [@MainActor () -> Void] in
            defer { waiting = [] }
            return waiting
        }
        now.forEach { $0() }
    }
}
#endif
