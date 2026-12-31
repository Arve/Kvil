// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ABTest",
    platforms: [.macOS("27.2.1")],
    products: [.library(name: "ABTest", targets: ["ABTest"])],
    targets: [
        .target(name: "ABTest"),
        .testTarget(name: "ABTestTests", dependencies: ["ABTest"]),
    ]
)
