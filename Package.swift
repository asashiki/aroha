// swift-tools-version:6.0
// Aroha — native anime player for Apple Silicon. Built with SwiftPM only (no Xcode project).
// libmpv comes from Homebrew (/opt/homebrew); see scripts/build-app.sh for packaging into Aroha.app.
import PackageDescription

let mpvInclude: [SwiftSetting] = [.unsafeFlags(["-Xcc", "-I/opt/homebrew/include"])]
let mpvLink: [LinkerSetting] = [.unsafeFlags(["-L/opt/homebrew/lib", "-Xlinker", "-rpath", "-Xlinker", "/opt/homebrew/lib"])]

let package = Package(
    name: "Aroha",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "ArohaApp", targets: ["ArohaApp"]),
        .executable(name: "aroha", targets: ["aroha"]),
    ],
    targets: [
        .systemLibrary(name: "CMpv", path: "app/Sources/CMpv"),
        // Shared by App and CLI: IPC protocol, snapshot schema, recipes, budget model, paths.
        .target(name: "ArohaKit", path: "app/Sources/ArohaKit"),
        .target(name: "Telemetry", dependencies: ["ArohaKit"], path: "app/Sources/Telemetry",
                linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "PlayerCore", dependencies: ["CMpv", "ArohaKit", "Telemetry"], path: "app/Sources/PlayerCore",
                swiftSettings: mpvInclude, linkerSettings: mpvLink),
        .target(name: "EmbyKit", dependencies: ["ArohaKit"], path: "app/Sources/EmbyKit",
                linkerSettings: [.linkedLibrary("sqlite3"), .linkedFramework("Security")]),
        .executableTarget(name: "ArohaApp", dependencies: ["ArohaKit", "PlayerCore", "Telemetry", "EmbyKit"],
                          path: "app/Sources/ArohaApp", swiftSettings: mpvInclude, linkerSettings: mpvLink),
        .executableTarget(name: "aroha", dependencies: ["ArohaKit"], path: "cli/Sources/aroha"),
        .testTarget(name: "ArohaKitTests", dependencies: ["ArohaKit", "EmbyKit"], path: "app/Tests/ArohaKitTests"),
    ],
    swiftLanguageModes: [.v5]
)
