// swift-tools-version: 6.0
import PackageDescription

// TishkaCore is the portable heart: pure logic on Foundation alone. It must build on Linux and
// Windows as well as macOS (CI checks both on every push). The island and every system adapter
// live in a per-platform shell: TishkaKit for macOS, TishkaWin for Windows.
var targets: [Target] = [
    .target(name: "TishkaCore"),
    .testTarget(name: "TishkaCoreTests", dependencies: ["TishkaCore"], resources: [.copy("Fixtures")]),
]
var binaryDependencies: [Target.Dependency] = ["TishkaCore"]

#if os(macOS)
targets += [
    .target(name: "TishkaKit", dependencies: ["TishkaCore"]),
    .testTarget(name: "TishkaKitTests", dependencies: ["TishkaKit"], resources: [.copy("Fixtures")]),
]
binaryDependencies.append("TishkaKit")
#elseif os(Windows)
targets += [
    .target(name: "TishkaWin", dependencies: ["TishkaCore"]),
    // A program of its own, for Windows gives one that has commands a console. See `TishkaProgram`.
    .executableTarget(name: "TishkaApp", dependencies: ["TishkaWin"],
                      linkerSettings: [.unsafeFlags(["-Xlinker", "/SUBSYSTEM:WINDOWS", "-Xlinker", "/ENTRY:mainCRTStartup"])]),
]
binaryDependencies.append("TishkaWin")
#endif

// One binary: the app when launched bare (macOS), a small CLI when given a command (everywhere).
targets.append(.executableTarget(name: "tishka", dependencies: binaryDependencies))

let package = Package(
    name: "Tishka",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "tishka", targets: ["tishka"])],
    targets: targets,
    swiftLanguageModes: [.v5]
)
