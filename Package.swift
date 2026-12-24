// swift-tools-version:6.0
// Aroha v2. Module graph (lower never imports higher):
//
//   ArohaCore      models, media-server clients (Emby / Jellyfin / Plex), accounts, SQLite cache, settings, log
//   ArohaDesign    colours, typography, reusable SwiftUI pieces, image loading (Nuke)
//   ArohaPlayer    libmpv engine, video surface, PlayerModel, playback session reporting
//   ArohaPluginSDK plugin protocol, manifest, host, contribution slots, JavaScriptCore script plugins
//   ArohaUI        app shell, browsing, detail, search, settings, modules centre, player screen
//   ArohaPlugins   built-in plugins (quality, filters, danmaku, Bangumi, pre-interpolation, watch together, ...)
//   ArohaVoice     voice between friends who watch together (LiveKit's build of WebRTC); imports nothing of Aroha
//
// The app target (App/, project.yml) only wires ArohaUI + ArohaPlugins together.
import PackageDescription

// Aroha's libmpv patches (real-time interpolation, Neural Engine upscaling) come from a locally built package.
// Tools/build.sh sets AROHA_MPV_PATH when that package sits next to this checkout. Without it the public
// upstream build is used: everything compiles and plays, minus those two features.
let mpvPath = Context.environment["AROHA_MPV_PATH"]
let mpvPackage = mpvPath?.split(separator: "/").last.map(String.init) ?? "mpv-build"
let mpv: Package.Dependency = mpvPath.map { .package(path: $0) }
    ?? .package(url: "https://github.com/edde746/mpv-build", revision: "101582ab6a0d162e57e8eac29dd00eadf42a18c3")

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
        .library(name: "ArohaVoice", targets: ["ArohaVoice"]),
        .executable(name: "aroha-probe", targets: ["aroha-probe"]),
    ],
    dependencies: [
        mpv,
        .package(url: "https://github.com/kean/Nuke", exact: "13.2.0"),
        .package(url: "https://github.com/livekit/webrtc-xcframework", exact: "150.7871.10"),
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
            .product(name: "MPVKit", package: mpvPackage),
        ]),
        .target(name: "ArohaPluginSDK", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer"]),
        .target(name: "ArohaUI", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer", "ArohaPluginSDK"]),
        .target(name: "ArohaPlugins", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer", "ArohaPluginSDK", "ArohaVoice"]),
        .target(name: "ArohaVoice", dependencies: [.product(name: "LiveKitWebRTC", package: "webrtc-xcframework")]),
        // Headless checks against a real server / mpv (no UI): `swift run aroha-probe <command>`.
        .executableTarget(name: "aroha-probe", dependencies: ["ArohaCore", "ArohaPlayer"]),
        .testTarget(name: "ArohaCoreTests", dependencies: ["ArohaCore"]),
        .testTarget(name: "ArohaUITests", dependencies: ["ArohaUI", "ArohaPluginSDK"]),
        .testTarget(name: "ArohaPluginsTests",
                    dependencies: ["ArohaPlugins", "ArohaPlayer", "ArohaPluginSDK", "ArohaCore", "ArohaVoice"]),
        .testTarget(name: "ArohaVoiceTests", dependencies: ["ArohaVoice"]),
    ],
    swiftLanguageModes: [.v6]
)
