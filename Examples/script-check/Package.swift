// swift-tools-version:6.0
// Runtime check of the script-plugin runtime: loads Examples/hello.arohaplugin into JavaScriptCore, runs its menu
// item and a `started` event through it, and prints what happened. `swift run --package-path Examples/script-check`.
import PackageDescription

let package = Package(
    name: "script-check",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Aroha", path: "../..")],
    targets: [
        .executableTarget(name: "script-check", dependencies: [.product(name: "ArohaPluginSDK", package: "Aroha")]),
    ]
)
