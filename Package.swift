// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Kvil",
    platforms: [.macOS("27.2.1")],  // TECH-001
    targets: [
        // Vendored and unmodified (D-007).
        .target(
            name: "CEBUR128", path: "ThirdParty/libebur128", exclude: ["COPYING"],
            sources: ["ebur128.c", "ebur128/once.pthread.c"], publicHeadersPath: ".",
            cSettings: [.headerSearchPath("queue"), .unsafeFlags(["-O2"])]),
        .target(
            name: "KvilLibrary", dependencies: ["CEBUR128"],
            linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "KvilNetwork"),
        .target(name: "KvilPlayback", dependencies: ["KvilNetwork"]),
        .target(name: "KvilVinyl"),
        .target(
            name: "KvilUI", dependencies: ["KvilLibrary", "KvilNetwork", "KvilPlayback", "KvilVinyl"]),
        .executableTarget(name: "KvilApp", dependencies: ["KvilPlayback", "KvilUI"]),
        .testTarget(name: "KvilLibraryTests", dependencies: ["KvilLibrary"]),
        .testTarget(
            name: "KvilPlaybackTests", dependencies: ["KvilNetwork", "KvilPlayback"]),
        .testTarget(name: "KvilNetworkTests", dependencies: ["KvilNetwork"]),
        .testTarget(name: "KvilVinylTests", dependencies: ["KvilVinyl"]),
        .testTarget(
            name: "KvilIntegrationTests",
            dependencies: ["KvilLibrary", "KvilNetwork", "KvilPlayback", "KvilUI"]),
        // Apart from the integration tests, whose timing the drawing of pages would disturb.
        .testTarget(
            name: "KvilPageTests",
            dependencies: ["KvilLibrary", "KvilNetwork", "KvilPlayback", "KvilUI", "KvilVinyl"]),
        .testTarget(
            name: "KvilUITests",
            dependencies: ["KvilNetwork", "KvilPlayback", "KvilUI", "KvilVinyl"]),
    ]
)
