// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "BetterSticky",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "BetterSticky", targets: ["BetterSticky"])],
    targets: [
        .executableTarget(name: "BetterSticky"),
        .testTarget(name: "BetterStickyTests", dependencies: ["BetterSticky"])
    ]
)
