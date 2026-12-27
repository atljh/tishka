import Foundation

/// What a hook of ours does where it is a program and not a line for `curl`: hands on what Claude Code says, and gives up after a second.
/// It says nothing itself, whatever happens: Claude would read it.
public enum HookPost {
    /// - Parameters:
    ///   - payload: the hook's JSON, as it came.
    ///   - app: where the session can be found again: what `IslandEvent.app` will be.
    ///   - socket: nil for the usual one.
    public static func send(_ payload: Data, app: String?, term: String?, socket: URL? = nil) {
        _ = SocketClient.request("POST", "/event", body: payload, headers: [(AppInfo.appHeader, app ?? ""), (AppInfo.termHeader, term ?? "")],
                                 socket: socket ?? Paths.usualSocket, timeout: 1)
    }
}
