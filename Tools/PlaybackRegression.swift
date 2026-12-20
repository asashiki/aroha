// Run via bash Tools/test-playback.sh. This deliberately exercises the real asynchronous libmpv path.
import AppKit
import ArohaCore
import Foundation

@main @MainActor
enum PlaybackRegression {
    struct Failure: Error { let message: String }

    static func wait(_ label: String, until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(4)
        while !condition() {
            if ContinuousClock.now > deadline { throw Failure(message: label) }
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    static func main() async {
        _ = NSApplication.shared
        guard ArohaPaths.logs.path.contains("aroha-player-test.") else { exit(2) }
        PlayerModel.engineOptionOverrides = ["vo": "null", "ao": "null", "hwdec": "no"]
        let player = PlayerModel()
        do {
            try await run(player, clip: URL(fileURLWithPath: CommandLine.arguments[1]))
            player.stop()
            try await Task.sleep(for: .milliseconds(350))
        } catch {
            print("FAIL", error, player.phase, player.position)
            player.stop()
            exit(1)
        }
    }

    static func run(_ player: PlayerModel, clip: URL) async throws {
        var started: [String] = []
        var completed: [String] = []
        var seeks: [Double] = []
        let observer = player.addObserver { event in
            switch event {
            case .started(let file, _): started.append(file.title)
            case .ended(let file, _, true): completed.append(file.title)
            case .seeked(let position): seeks.append(position)
            default: break
            }
        }
        defer { player.removeObserver(observer) }

        // Each real EOF leaves keep-open paused. The replacement must release its own gate.
        for n in 1...3 {
            var episode = PlaybackRequest(url: clip, title: "Episode \(n)")
            episode.startPosition = 11
            player.load(episode)
            try await wait("start \(n)") { player.phase == .playing && !player.isPaused }
            try await wait("finish \(n)") { player.phase == .ended }
        }
        guard started == ["Episode 1", "Episode 2", "Episode 3"], started == completed else {
            throw Failure(message: "duplicated or missing playback event")
        }
        print("PASS two replacements after natural EOF")

        let sample = PlaybackRequest(url: clip, title: "Seek")
        player.load(sample)
        try await wait("initial load") { player.phase == .playing }
        player.seek(to: 5.25)
        try await wait("non-keyframe seek") { seeks.last == 5.25 && player.phase == .playing }
        let previousCount = seeks.count
        player.seek(to: 7)
        player.seek(by: 2)
        player.seek(by: -5.5)
        try await wait("direction reversal") { seeks.last == 3.5 && player.phase == .playing }
        let actual = Double(await player.property("time-pos") ?? "") ?? -1
        guard seeks.count == previousCount + 1, (3.45...4.0).contains(actual) else {
            throw Failure(message: "wrong final position \(actual), seek completions \(seeks)")
        }
        print("PASS single and burst seeks, final mpv time \(actual)")

        let missing = clip.deletingLastPathComponent().appendingPathComponent("retry.mp4")
        player.load(PlaybackRequest(url: missing, title: "Retry"))
        try await wait("load error") { if case .failed = player.phase { return true }; return false }
        try FileManager.default.copyItem(at: clip, to: missing)
        player.retry()
        try await wait("retry") { player.phase == .playing && started.last == "Retry" }
        print("PASS missing file and retry")

        let slow = player.addTrackProvider { _ in
            try? await Task.sleep(for: .seconds(5))
            return []
        }
        player.session.stallTimeout = .milliseconds(150)
        player.load(sample)
        try await wait("stalled load") { if case .failed = player.phase { return true }; return false }
        player.retry()
        try await Task.sleep(for: .milliseconds(40))
        player.stop()
        player.removeTrackProvider(slow)
        try await Task.sleep(for: .milliseconds(250))
        guard player.phase == .idle, player.request == nil else { throw Failure(message: "reopened after exit") }
        player.session.stallTimeout = .seconds(30)
        player.load(sample)
        try await wait("reopen") { player.phase == .playing && started.last == "Seek" }
        print("PASS timeout, exit during retry, reopen")
    }
}
