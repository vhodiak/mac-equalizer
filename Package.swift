// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MacEqualizer",
    platforms: [
        // Core Audio process taps with aggregate devices need macOS 14.4+.
        .macOS("14.4")
    ],
    products: [
        .executable(name: "MacEqualizer", targets: ["MacEqualizer"])
    ],
    targets: [
        // Platform-neutral DSP and data model. Unit-tested.
        .target(
            name: "EQCore",
            path: "Sources/EQCore"
        ),
        // Menu bar app: Core Audio plumbing + SwiftUI.
        .executableTarget(
            name: "MacEqualizer",
            dependencies: ["EQCore"],
            path: "Sources/MacEqualizer"
        ),
        .testTarget(
            name: "EQCoreTests",
            dependencies: ["EQCore"],
            path: "Tests/EQCoreTests"
        )
    ]
)
