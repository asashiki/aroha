// swift-tools-version:6.0
// Runtime check of ArohaVoice: this program is the room, every person is a process of its own, the microphones are
// spoken files made with `say -o`. No device is opened, nothing is played, all traffic stays on this machine.
// Exit code 0 only when every scenario passes; what failed is kept in /tmp/aroha-voice/check-failed with the reasons.
// From the repository root:
//
//   export CFFIXED_USER_HOME=/tmp/aroha-voice/home
//   swift run -c release --package-path Examples/voice-check --scratch-path /tmp/aroha-voice-build/check voice-check
//   ... voice-check hear mic-off no-mic restart room-lost blocked volume   (any subset; --serial: one at a time)
//   ... voice-check self-test                                             (the sound comparison on synthetic data)
//   ... voice-check busy                                                  (not in the full run: 20 s on a loaded Mac)
import PackageDescription

let package = Package(
    name: "voice-check",
    platforms: [.macOS(.v14)],
    dependencies: [.package(name: "Aroha", path: "../..")],
    targets: [
        .executableTarget(name: "voice-check", dependencies: [.product(name: "ArohaVoice", package: "Aroha")]),
    ],
    swiftLanguageModes: [.v6]
)
