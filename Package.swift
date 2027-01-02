// swift-tools-version:6.0
// Aroha v2. Module graph (lower never imports higher):
//
//   ArohaCore      models, media-server clients (Emby / Jellyfin / Plex), accounts, SQLite cache, settings, log
//   ArohaDesign    colours, typography, reusable SwiftUI pieces, image loading (Nuke)
//   ArohaPlayer    libmpv engine, video surface, PlayerModel, playback session reporting
//   ArohaPages     what the pages of the Mac and the phone show: home, libraries, detail, item actions, downloads; no views
//   ArohaDanmaku   comments over the film: matching, settings, the layer that draws them
//   ArohaPluginSDK plugin protocol, manifest, host, contribution slots, JavaScriptCore script plugins
//   ArohaBangumi   Bangumi for the Mac and the phone: the account, the 在看 list, matching, sending what was watched; no views
//   ArohaTogether  watching together for the Mac and the phone: the room, finding its episode, talking; of views only the faces
//   ArohaUI        app shell, browsing, detail, search, settings, modules centre, player screen
//   ArohaPlugins   built-in plugins (quality, filters, danmaku, Bangumi, pre-interpolation, watch together, ...)
//   ArohaVoice     voice between friends who watch together (LiveKit's build of WebRTC); imports nothing of Aroha
//   ArohaControl   what the app and the `aroha` command line tool say to each other; imports nothing of Aroha
//
// The app target (App/, project.yml) only wires ArohaUI + ArohaPlugins together. The `aroha` tool is a target of
// project.yml as well (Sources/aroha-cli), because it goes into the app.
import PackageDescription

// libmpv with Aroha's patches (real-time interpolation, Neural Engine upscaling), prebuilt and public.
// To try a local build of it, set AROHA_MPV_PATH to a checkout of that repository.
let mpvPath = Context.environment["AROHA_MPV_PATH"]
let mpvPackage = mpvPath?.split(separator: "/").last.map(String.init) ?? "mpv-build"
let mpv: Package.Dependency = mpvPath.map { .package(path: $0) }
    ?? .package(url: "https://github.com/asashiki/mpv-build", revision: "88148aab9e12025aa8b461e80f344196307b9acb")

let package = Package(
    name: "Aroha",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14), .iOS("17.4")],
    products: [
        .library(name: "ArohaCore", targets: ["ArohaCore"]),
        .library(name: "ArohaDesign", targets: ["ArohaDesign"]),
        .library(name: "ArohaPlayer", targets: ["ArohaPlayer"]),
        .library(name: "ArohaPages", targets: ["ArohaPages"]),
        .library(name: "ArohaDanmaku", targets: ["ArohaDanmaku"]),
        .library(name: "ArohaPluginSDK", targets: ["ArohaPluginSDK"]),
        .library(name: "ArohaBangumi", targets: ["ArohaBangumi"]),
        .library(name: "ArohaTogether", targets: ["ArohaTogether"]),
        .library(name: "ArohaUI", targets: ["ArohaUI"]),
        .library(name: "ArohaPlugins", targets: ["ArohaPlugins"]),
        .library(name: "ArohaVoice", targets: ["ArohaVoice"]),
        .library(name: "ArohaControl", targets: ["ArohaControl"]),
        .executable(name: "aroha-probe", targets: ["aroha-probe"]),
    ],
    dependencies: [
        mpv,
        .package(url: "https://github.com/kean/Nuke", exact: "13.2.0"),
        .package(url: "https://github.com/livekit/webrtc-xcframework", exact: "150.7871.10"),
    ],
    targets: [
        // Speech recognition on the device. The source of this build, with the changes for subtitles, is the branch `aroha`.
        .binaryTarget(name: "CTinyASR", url: "https://github.com/asashiki/tinyasr/releases/download/aroha-3/CTinyASR.xcframework.zip",
                      checksum: "b6e025c82f8bd39a209b227be986ab0b3c84a561c6aa41e7e6b97e63b3c9fef8"),
        .target(name: "ArohaCore", dependencies: ["CTinyASR"], linkerSettings: [.linkedLibrary("sqlite3")]),
        .target(name: "ArohaDesign", dependencies: [
            "ArohaCore",
            .product(name: "Nuke", package: "Nuke"),
            .product(name: "NukeUI", package: "Nuke"),
        ]),
        .target(name: "ArohaPlayer", dependencies: [
            "ArohaCore",
            .product(name: "MPVKit", package: mpvPackage),
        ], linkerSettings: [.linkedFramework("CoreML", .when(platforms: [.iOS]))]),
        .target(name: "ArohaPages", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer"]),
        .target(name: "ArohaDanmaku", dependencies: ["ArohaCore", "ArohaPlayer"]),
        .target(name: "ArohaPluginSDK", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPlayer"]),
        .target(name: "ArohaBangumi", dependencies: ["ArohaCore", "ArohaPlayer", "ArohaPluginSDK"]),
        .target(name: "ArohaTogether", dependencies: ["ArohaBangumi", "ArohaCore", "ArohaDesign", "ArohaPlayer", "ArohaPluginSDK", "ArohaVoice"]),
        .target(name: "ArohaUI", dependencies: ["ArohaCore", "ArohaDesign", "ArohaPages", "ArohaPlayer", "ArohaPluginSDK"]),
        .target(name: "ArohaControl"),
        .executableTarget(name: "aroha-cli", dependencies: ["ArohaControl"]),
        .target(name: "ArohaPlugins", dependencies: ["ArohaBangumi", "ArohaCore", "ArohaDanmaku", "ArohaDesign", "ArohaPages", "ArohaPlayer", "ArohaPluginSDK", "ArohaTogether", "ArohaVoice", "ArohaControl"]),
        // RNNoise 0.1.1 as it is, without the reader for other models. `common` is its only name without a prefix.
        .target(name: "CRNNoise", cSettings: [.define("common", to: "rnn_common")]),
        .target(name: "ArohaVoice", dependencies: ["CRNNoise", .product(name: "LiveKitWebRTC", package: "webrtc-xcframework")]),
        // Headless checks against a real server / mpv (no UI): `swift run aroha-probe <command>`.
        .executableTarget(name: "aroha-probe", dependencies: ["ArohaCore", "ArohaPlayer"]),
        .testTarget(name: "ArohaCoreTests", dependencies: ["ArohaCore"]),
        .testTarget(name: "ArohaUITests", dependencies: ["ArohaUI", "ArohaPluginSDK", "ArohaPlayer"]),
        .testTarget(name: "ArohaPluginsTests",
                    dependencies: ["ArohaPlugins", "ArohaBangumi", "ArohaDanmaku", "ArohaPages", "ArohaPlayer", "ArohaPluginSDK", "ArohaCore", "ArohaTogether", "ArohaVoice", "ArohaControl"]),
        .testTarget(name: "ArohaVoiceTests", dependencies: ["ArohaVoice"]),
    ],
    swiftLanguageModes: [.v6]
)
