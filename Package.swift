// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Musica",
    platforms: [.macOS("27.2.1")],  // TECH-001
    targets: [
        // Vendored and unmodified (D-007).
        .target(
            name: "CEBUR128", path: "ThirdParty/libebur128", exclude: ["COPYING"],
            sources: ["ebur128.c", "ebur128/once.pthread.c"], publicHeadersPath: ".",
            cSettings: [.headerSearchPath("queue"), .unsafeFlags(["-O2"])]),
        .target(
            name: "MusicaLibrary", dependencies: ["CEBUR128"],
            linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "MusicaNetwork"),
        .target(name: "MusicaPlayback", dependencies: ["MusicaNetwork"]),
        .target(name: "MusicaVinyl"),
        .target(
            name: "MusicaUI", dependencies: ["MusicaLibrary", "MusicaNetwork", "MusicaPlayback", "MusicaVinyl"]),
        .executableTarget(name: "MusicaApp", dependencies: ["MusicaPlayback", "MusicaUI"]),
        .testTarget(name: "MusicaLibraryTests", dependencies: ["MusicaLibrary"]),
        .testTarget(
            name: "MusicaPlaybackTests", dependencies: ["MusicaNetwork", "MusicaPlayback"]),
        .testTarget(name: "MusicaNetworkTests", dependencies: ["MusicaNetwork"]),
        .testTarget(name: "MusicaVinylTests", dependencies: ["MusicaVinyl"]),
        .testTarget(
            name: "MusicaIntegrationTests",
            dependencies: ["MusicaLibrary", "MusicaPlayback", "MusicaUI"]),
        .testTarget(
            name: "MusicaUITests",
            dependencies: ["MusicaNetwork", "MusicaPlayback", "MusicaUI", "MusicaVinyl"]),
    ]
)
