#if os(Windows)
import Foundation
import TishkaCore
import WinSDK

/// The way back to the window a coding session runs in. Its hook looks for the window, for only the hook is started by the
/// session; the name it goes by (`window.<handle>.<process>`) comes back with the click.
///
/// ponytail: the window, not the tab: Windows Terminal does not say which tab a process is in.
enum SessionWindow {
    /// The window of the session that has started this process.
    static func find() -> String? {
        let parents = ancestors()
        // A console tells itself, one inside Windows Terminal too: its own window is hidden there, and belongs to the terminal's.
        // The hook may have been given a console of its own, which nobody sees, so its parents are asked.
        for parent in parents {
            FreeConsole()
            guard AttachConsole(parent.id), let console = GetConsoleWindow(), let window = GetAncestor(console, UINT(GA_ROOTOWNER)), IsWindowVisible(window) else { continue }
            return name(window)
        }
        // An editor with a terminal in it.
        for parent in parents {
            if parent.name.lowercased() == "explorer.exe" { return nil }   // what it started is not in one of its windows
            if let window = window(of: parent.id) { return name(window) }
        }
        return nil
    }

    /// Brings the window of that name to the front.
    /// - Returns: false when it is gone, or was none.
    static func bringForward(_ name: String?) -> Bool {
        let parts = (name ?? "").split(separator: ".")
        guard parts.count == 3, parts[0] == "window", let handle = UInt(parts[1]), let process = DWORD(parts[2]), let window = HWND(bitPattern: handle),
              IsWindow(window), owner(window) == process else { return false }   // handles are given out again
        if IsIconic(window) { ShowWindow(window, SW_RESTORE) }
        return SetForegroundWindow(window)
    }

    private static func name(_ window: HWND) -> String { "window.\(UInt(bitPattern: window)).\(owner(window))" }

    private static func owner(_ window: HWND) -> DWORD {
        var process: DWORD = 0
        GetWindowThreadProcessId(window, &process)
        return process
    }

    /// Whoever started this process, whoever started that one, and so on.
    private static func ancestors() -> [(id: DWORD, name: String)] {
        guard let list = CreateToolhelp32Snapshot(DWORD(TH32CS_SNAPPROCESS), 0), list != INVALID_HANDLE_VALUE else { return [] }
        defer { CloseHandle(list) }
        var known: [DWORD: (parent: DWORD, name: String)] = [:], entry = PROCESSENTRY32W()
        entry.dwSize = DWORD(MemoryLayout<PROCESSENTRY32W>.size)
        var more = Process32FirstW(list, &entry)
        while more {
            let name = withUnsafeBytes(of: entry.szExeFile) { String(decoding: $0.bindMemory(to: WCHAR.self).prefix { $0 != 0 }, as: UTF16.self) }
            known[entry.th32ProcessID] = (entry.th32ParentProcessID, name)
            more = Process32NextW(list, &entry)
        }
        var out: [(id: DWORD, name: String)] = [], seen: Set<DWORD> = [0, GetCurrentProcessId()], next = known[GetCurrentProcessId()]?.parent
        while let id = next, seen.insert(id).inserted, let process = known[id] {
            out.append((id, process.name))
            next = process.parent
        }
        return out
    }

    /// The main window of a process: one that is seen, has a title and belongs to no other.
    private static func window(of process: DWORD) -> HWND? {
        var window = FindWindowExW(nil, nil, nil, nil)
        for _ in 0..<10_000 {
            guard let this = window else { return nil }
            if owner(this) == process, IsWindowVisible(this), GetWindow(this, UINT(GW_OWNER)) == nil, GetWindowTextLengthW(this) > 0,
               GetWindowLongW(this, GWL_EXSTYLE) & LONG(WS_EX_TOOLWINDOW) == 0 { return this }
            window = FindWindowExW(nil, this, nil, nil)
        }
        return nil
    }
}
#endif
