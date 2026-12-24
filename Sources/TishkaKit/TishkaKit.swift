import AppKit
import TishkaCore

/// Entry point of the Mac side. `tishka` with no arguments is the app; with a command it is a small CLI.
public enum TishkaApp {
    @MainActor public static func main() {
        print("\(AppInfo.name) \(AppInfo.version)")   // replaced by the real entry point during wiring
    }
}
