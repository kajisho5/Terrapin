// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TerrapinIPC",
    platforms: [.macOS(.v14)],
    products: [.library(name: "TerrapinIPC", targets: ["TerrapinIPC"])],
    targets: [
        .target(name: "TerrapinIPC"),
        .testTarget(name: "TerrapinIPCTests", dependencies: ["TerrapinIPC"]),
    ]
)
