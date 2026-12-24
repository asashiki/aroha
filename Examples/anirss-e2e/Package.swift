// swift-tools-version:6.0
// Drives Aroha's own code (service manager, downloaded shows, the anirss module, playback) against source.mjs.
// Run `Examples/anirss-e2e/run.sh`; the executable alone does nothing useful.
import PackageDescription

let package = Package(
    name: "anirss-e2e",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Aroha", path: "../..")],
    targets: [
        .executableTarget(name: "anirss-e2e", dependencies: [.product(name: "ArohaPluginSDK", package: "Aroha")]),
    ]
)
