// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Musica",
    platforms: [.macOS("27.2.1")],  // TECH-001
    targets: [
        .target(name: "MusicaLibrary", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "MusicaPlayback"),
        .target(name: "MusicaUI", dependencies: ["MusicaLibrary", "MusicaPlayback"]),
        .executableTarget(name: "MusicaApp", dependencies: ["MusicaPlayback", "MusicaUI"]),
        .testTarget(name: "MusicaLibraryTests", dependencies: ["MusicaLibrary"]),
        .testTarget(name: "MusicaPlaybackTests", dependencies: ["MusicaPlayback"]),
        .testTarget(
            name: "MusicaIntegrationTests",
            dependencies: ["MusicaLibrary", "MusicaPlayback", "MusicaUI"]),
        .testTarget(name: "MusicaUITests", dependencies: ["MusicaUI"]),
    ]
)
