import TishkaCore
#if canImport(TishkaKit)
import TishkaKit

MainActor.assumeIsolated { TishkaApp.main() }
#else
// No island on this platform yet: the portable commands still work. Replaced during wiring.
print("\(AppInfo.name) \(AppInfo.version)")
#endif
