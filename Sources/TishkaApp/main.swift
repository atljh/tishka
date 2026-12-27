#if os(Windows)
import TishkaWin

MainActor.assumeIsolated { TishkaProgram.runApp() }
#endif
