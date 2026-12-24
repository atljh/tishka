// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tishka",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "tishka", targets: ["tishka"])],
    targets: [
        // Pure logic: Foundation only, no AppKit, no SwiftUI. Everything in here is unit-tested.
        .target(name: "TishkaCore"),
        // The Mac side: the island, the menu bar, and every system adapter.
        .target(name: "TishkaKit", dependencies: ["TishkaCore"]),
        // The binary: the app when launched bare, a small CLI when given a command.
        .executableTarget(name: "tishka", dependencies: ["TishkaKit"]),
        .testTarget(name: "TishkaCoreTests", dependencies: ["TishkaCore"]),
        .testTarget(name: "TishkaKitTests", dependencies: ["TishkaKit"]),
    ],
    swiftLanguageModes: [.v5]
)
