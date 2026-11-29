// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TerrapinCore",
    platforms: [.macOS(.v14)],
    products: [.library(name: "TerrapinCore", targets: ["TerrapinCore"])],
    targets: [
        .target(name: "TerrapinCore"),
        .testTarget(name: "TerrapinCoreTests", dependencies: ["TerrapinCore"]),
    ]
)
