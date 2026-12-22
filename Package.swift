// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "SideSlab",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "SideSlab"),
        .testTarget(name: "SideSlabTests", dependencies: ["SideSlab"]),
    ]
)
