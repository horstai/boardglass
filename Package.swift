// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Boardglass",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "BoardglassKit", targets: ["BoardglassKit"]),
        .executable(name: "BoardglassApp", targets: ["BoardglassApp"]),
        .executable(name: "boardglass-cli", targets: ["BoardglassCLI"]),
    ],
    targets: [
        .target(name: "BoardglassKit"),
        .executableTarget(name: "BoardglassApp", dependencies: ["BoardglassKit"]),
        // Built as boardglass-cli, because a Mac's disk can't hold "Boardglass" and "boardglass" side by side; installed as boardglass.
        .executableTarget(name: "BoardglassCLI", dependencies: ["BoardglassKit"]),
        .testTarget(name: "BoardglassKitTests", dependencies: ["BoardglassKit"]),
    ]
)
