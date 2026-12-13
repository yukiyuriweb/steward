// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Steward",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "Steward",
            path: "Sources/Steward"
        ),
        .testTarget(
            name: "StewardTests",
            dependencies: ["Steward"],
            path: "Tests/StewardTests"
        ),
    ]
)
