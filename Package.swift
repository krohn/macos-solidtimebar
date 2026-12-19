// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SolidtimeBar",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "SolidtimeBar"),
        .testTarget(name: "SolidtimeBarTests", dependencies: ["SolidtimeBar"]),
    ]
)
