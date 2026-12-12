// swift-tools-version: 5.10
// RSCore: platform-independent core of Reality Shift AI (command parsing, session memory,
// prompt composition, local render planning). Foundation only, so `swift test` also runs on
// Linux / CI without a device.
import PackageDescription

let package = Package(
    name: "RSCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RSCore", targets: ["RSCore"]),
    ],
    targets: [
        .target(
            name: "RSCore",
            resources: [.copy("Resources/lexicon.json")]
        ),
        .testTarget(
            name: "RSCoreTests",
            dependencies: ["RSCore"],
            resources: [.copy("Resources/commands.json")]
        ),
    ]
)
