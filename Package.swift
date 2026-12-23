// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Musica",
    platforms: [.macOS("27.2.1")],  // TECH-001
    targets: [
        .target(name: "MusicaLibrary", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "MusicaUI", dependencies: ["MusicaLibrary"]),
        .executableTarget(name: "MusicaApp", dependencies: ["MusicaUI"]),
        .testTarget(name: "MusicaLibraryTests", dependencies: ["MusicaLibrary"]),
        .testTarget(name: "MusicaUITests", dependencies: ["MusicaUI"]),
    ]
)
