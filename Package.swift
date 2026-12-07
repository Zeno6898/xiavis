// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XiaMingEr",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "XiaCore", targets: ["XiaCore"]),
        .executable(name: "xia-query", targets: ["XiaQuery"])
    ],
    targets: [
        .target(name: "XiaCore"),
        .executableTarget(name: "XiaQuery", dependencies: ["XiaCore"]),
        .testTarget(name: "XiaCoreTests", dependencies: ["XiaCore"])
    ]
)
