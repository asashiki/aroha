// swift-tools-version:6.0
// Aroha v2 — pure Swift macOS player. Module graph (lower never imports higher):
//
//   ArohaCore      models, media-server clients (Emby / Jellyfin / Plex), accounts, SQLite cache, settings, log
//   ArohaDesign    colours, typography, reusable SwiftUI pieces, image loading (Nuke)
//   ArohaPlayer    libmpv engine, video surface, PlayerModel, playback session reporting
//   ArohaPluginSDK plugin protocol, manifest, host, contribution slots, JavaScriptCore script plugins
//   ArohaUI        app shell, browsing, detail, search, settings, modules centre, player screen
//   ArohaPlugins   built-in plugins (quality, filters, danmaku, Bangumi, pre-interpolation, watch together, ...)
//
// The app target (App/, project.yml) only wires ArohaUI + ArohaPlugins together.
import PackageDescription

let package = Package(
    name: "Aroha",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ArohaCore", targets: ["ArohaCore"]),
        .library(name: "ArohaDesign", targets: ["ArohaDesign"]),
        .library(name: "ArohaPlayer", targets: ["ArohaPlayer"]),
        .library(name: "ArohaPluginSDK", targets: ["ArohaPluginSDK"]),
        .library(name: "ArohaUI", targets: ["ArohaUI"]),
        .library(name: "ArohaPlugins", targets: ["ArohaPlugins"]),
        .executable(name: "aroha-probe", targets: ["aroha-probe"]),
    ],
    dependencies: [
        .package(path: "../aroha-mpv-build"),
        .package(url: "https://github.com/kean/Nuke", exact: "13.2.0"),
    ],
    targets: [
        .target(name: "ArohaCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "ArohaDesign", dependencies: [
            "ArohaCore",
            .product(name: "Nuke", package: "Nuke"),
            .product(name: "NukeUI", package: "Nuke"),
        ]),
        .target(name: "ArohaPlayer", dependencies: [
            "ArohaCore",
            .product(name: "MPVKit", package: "aroha-mpv-build"),
        ]),
        .target(name: "ArohaPluginSDK", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer"]),
        .target(name: "ArohaUI", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer", "ArohaPluginSDK"]),
        .target(name: "ArohaPlugins", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer", "ArohaPluginSDK"]),
        // Headless checks against a real server / mpv (no UI): `swift run aroha-probe <command>`.
        .executableTarget(name: "aroha-probe", dependencies: ["ArohaCore", "ArohaPlayer"]),
        .testTarget(name: "ArohaCoreTests", dependencies: ["ArohaCore"]),
    ],
    swiftLanguageModes: [.v6]
)
