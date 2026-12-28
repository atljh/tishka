import Foundation
import TishkaCore
#if canImport(TishkaKit)
import TishkaKit

MainActor.assumeIsolated { TishkaApp.main() }
#elseif canImport(TishkaWin)
import TishkaWin

exit(MainActor.assumeIsolated { TishkaProgram.runCommand() })
#else
// No island on this platform yet, only the commands.
MainActor.assumeIsolated { L10n.language = L10n.resolve(SettingsStore().value.language) }
exit(CLI.run(Array(CommandLine.arguments.dropFirst())) ?? CLI.run(["help"]) ?? 0)
#endif
