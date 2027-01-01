// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "NeedlecamTest", platforms: [.macOS("27.2.1")],
    targets: [
        // A copy of Tools/ABTest with half speed and SmoothClock added.
        .target(name: "ABTest"),
        .target(name: "Groove"),
        .executableTarget(name: "Needlecam", dependencies: ["ABTest", "Groove"]),
        .testTarget(name: "NeedlecamTests", dependencies: ["ABTest", "Groove"]),
    ])
