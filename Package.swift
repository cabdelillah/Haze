// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Haze",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Haze",
            path: "Sources/Haze"
        ),
        .testTarget(
            name: "HazeTests",
            dependencies: ["Haze"],
            path: "Tests/HazeTests"
        ),
    ]
)
