// swift-tools-version: 6.0
import PackageDescription

// TishkaCore is the portable heart: pure logic on Foundation alone. It must build on Linux and
// Windows as well as macOS (CI checks Linux on every push). The island and every system adapter
// live in a per-platform shell; today there is one, TishkaKit, for macOS.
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
