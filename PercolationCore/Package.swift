// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "PercolationCore",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "PercolationCore", targets: ["PercolationCore"])
    ],
    targets: [
        .target(name: "PercolationCore"),
        .testTarget(name: "PercolationCoreTests", dependencies: ["PercolationCore"]),
    ]
)
