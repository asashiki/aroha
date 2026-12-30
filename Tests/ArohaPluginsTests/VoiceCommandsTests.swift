import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaVoice

/// The phrases of the player, and one of the window, which isn't there without one.
@MainActor private func matcher() -> CommandMatcher {
    CommandMatcher(PlayerActions.shared.list.filter { $0.owner.isEmpty } + [
        PlayerAction("window", summary: "", phrases: [.init("全屏", ["fullscreen": .bool(true)])]) { _ in .null },
        PlayerAction("danmaku", summary: "", phrases: [.init("打开弹幕", ["on": .bool(true)])]) { _ in .null },
    ])
}

@MainActor @Suite struct CommandMatcherTests {
    private func found(_ text: String) -> String {
        guard let command = matcher().match(text) else { return "-" }
        return command.action + command.arguments.sorted { $0.key < $1.key }.map { argument in
            " \(argument.key)=" + (argument.value.number.map { "\($0)" } ?? argument.value.bool.map { "\($0)" } ?? "?")
        }.joined()
    }

    @Test(arguments: [
        ("截图。", "screenshot"), ("帮我截个图吧。", "screenshot"), ("暂停一下", "pause"), ("继续播放，", "play"),
        ("快进", "skip seconds=10.0"), ("快进30秒钟。", "skip seconds=30.0"), ("快进一分半", "skip seconds=90.0"),
        ("倒回去十五秒", "skip seconds=-15.0"), ("后退两分钟", "skip seconds=-120.0"),
        ("跳到12分半。", "seek position=750.0"), ("跳到一小时二十分", "seek position=4800.0"), ("跳到三分二十秒", "seek position=200.0"),
        ("跳到半小时", "seek position=1800.0"), ("1.5倍速，", "speed value=1.5"), ("两倍速", "speed value=2.0"), ("恢复原速", "speed value=1.0"),
        ("音量调到八十", "volume value=80.0"), ("音量一百二", "volume value=120.0"), ("声音小一点", "volume by=-10.0"),
        ("取消静音", "mute on=false"), ("全屏", "window fullscreen=true"), ("下一集。", "next"), ("请放下一集吧", "next"),
    ]) func commandsAreFound(text: String, wanted: String) { #expect(found(text) == wanted) }

    /// What the recognition really wrote for commands that were spoken clearly.
    @Test(arguments: [("结一下，", "screenshot"), ("听一下，", "pause"), ("关掉字母，", "subtitles on=false"), ("到回去五秒，", "skip seconds=-5.0"),
                      ("跳到12分版。", "seek position=750.0")])
    func theSameSoundCounts(text: String, wanted: String) { #expect(found(text) == wanted) }

    @Test(arguments: ["我们先停下来想一想", "你看这个截图", "他说下一集更好看", "快进去", "静音模式怎么开", "跳到", "快进三十", "三十秒", "音量", "一下", "吧", "", "。"])
    func otherTalkIsLeftAlone(text: String) { #expect(found(text) == "-") }

    /// Leaving the film takes the very words.
    @Test(arguments: ["下一级", "下一季", "上一级", "关闭博放", "像一集"]) func leavingNeedsTheWords(text: String) { #expect(found(text) == "-") }

    @Test func linesOfTheFilmAreKnown() {
        #expect(CommandMatcher.isInFilm("停一下。", ["你给我停一下！"]))
        #expect(CommandMatcher.isInFilm("听一下", ["等等", "停一下"]))
        #expect(!CommandMatcher.isInFilm("暂停", ["你给我停一下！", ""]))
        #expect(!CommandMatcher.isInFilm("。", ["你好"]))
    }
}

/// Answers in place of OpenRouter.
private final class FakeJev: URLProtocol {
    nonisolated(unsafe) static var reply = (status: 200, body: "")
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let isRight = request.url?.path == "/api/v1/decisions" && request.value(forHTTPHeaderField: "Authorization") == "Bearer test"
        let response = HTTPURLResponse(url: request.url!, statusCode: isRight ? Self.reply.status : 404, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor @Suite(.serialized) struct JevChooserTests {
    private func choose(_ text: String, _ phrase: String, likelihood: Double, holds: Double) async throws -> SpokenCommand? {
        let templates = matcher().templates
        // Keys are given anew for each question, in the order of the phrases.
        let key = JevChooser.options(templates).first { $0.value.command.phrase == phrase }?.key ?? "missing"
        FakeJev.reply = (200, """
        {"answers":{"pick":{"type":"choice","choice":"\(key)","confidence":0.9,"probabilities":{"\(key)":\(likelihood)}},"holds":{"type":"noul","noul":\(holds)}}}
        """)
        return try await JevChooser(service: DecisionService(key: "test", protocols: [FakeJev.self])).choose(text, templates)
    }

    @Test func aSureAnswerCounts() async throws {
        #expect(try await choose("往后倒个二十秒吧", "倒回去五秒", likelihood: 0.95, holds: 0.97)
            == SpokenCommand(action: "skip", arguments: ["seconds": .number(-20)], phrase: "倒回去五秒"))
        #expect(try await choose("把这个画面存下来", "截图", likelihood: 0.95, holds: 0.97)?.action == "screenshot")
    }

    @Test func aDoubtfulOneDoesNot() async throws {
        #expect(try await choose("这画面真好看", "截图", likelihood: 0.95, holds: 0.3) == nil)
        #expect(try await choose("弄一下那个", "截图", likelihood: 0.5, holds: 0.95) == nil)
    }

    @Test func leavingTheFilmIsNoOption() async {
        let names = Set(JevChooser.options(matcher().templates).values.map(\.command.action))
        #expect(names.isDisjoint(with: ["next", "previous", "close"]) && names.contains("screenshot"))
        await #expect(throws: AIProblem.unreadable) { try await choose("换一集", "下一集", likelihood: 1, holds: 1) }
    }

    @Test func aRefusalIsSaid() async {
        FakeJev.reply = (401, "{}")
        await #expect(throws: AIProblem.key) {
            try await JevChooser(service: DecisionService(key: "test", protocols: [FakeJev.self])).choose("那个", matcher().templates)
        }
    }
}

/// Real recognition of recorded sound, free and on this Mac. Skipped unless `AROHA_REAL_VOICE` names a JSON file:
/// `models` (folder), `out` (file for the result), `clips` (16 kHz mono WAV files of 16 bits).
private struct Plan: Decodable {
    var models: String, out: String, clips: [String]
    static let given = ProcessInfo.processInfo.environment["AROHA_REAL_VOICE"]
        .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }
}

@MainActor @Suite(.enabled(if: Plan.given != nil)) struct RealVoiceTests {
    @Test func recordings() async throws {
        let plan = try #require(Plan.given), matcher = matcher()
        let speech = CommandSpeech(source: LocalSpeech(folder: URL(fileURLWithPath: plan.models)))
        try await speech.prepare()
        var out = ""
        for clip in plan.clips {
            let samples = try Data(contentsOf: URL(fileURLWithPath: clip)).dropFirst(44).withUnsafeBytes { $0.bindMemory(to: Int16.self).map { Float($0) / 32768 } }
            var cutter = UtteranceCutter()
            out += "== \(clip)\n"
            for start in stride(from: 0, to: samples.count, by: 1600) {
                for utterance in cutter.take(Array(samples[start..<min(start + 1600, samples.count)])) {
                    let clock = ContinuousClock(), begin = clock.now
                    let text = try await speech.recognise(utterance.samples, speechEnd: utterance.speechEnd, hints: matcher.hints)
                    let command = matcher.match(text)
                    out += String(format: "%7.1f s  %3.0f ms  ", Double(start) / 16000, begin.duration(to: clock.now) / .milliseconds(1))
                        + "\(text)  \(command.map { "→ \($0.action) \($0.arguments.compactMapValues { $0.number ?? $0.bool.map { $0 ? 1 : 0 } })" } ?? "")\n"
                }
            }
        }
        try out.write(toFile: plan.out, atomically: true, encoding: .utf8)
    }
}
