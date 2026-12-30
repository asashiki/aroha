import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaVoice

/// The phrases of the player, and those of the window and the modules, which aren't there without them.
@MainActor private func matcher() -> CommandMatcher {
    func switching(_ name: String, _ argument: String, on: String, off: String) -> PlayerAction {
        PlayerAction(name, summary: "", phrases: [.init(on, [argument: .bool(true)]), .init(off, [argument: .bool(false)])]) { _ in .null }
    }
    return CommandMatcher(PlayerActions.shared.list.filter { $0.owner.isEmpty } + [
        switching("window", "fullscreen", on: "全屏", off: "退出全屏"), switching("danmaku", "on", on: "打开弹幕", off: "关掉弹幕"),
        switching("upscale", "on", on: "打开超分", off: "关掉超分"), switching("smooth", "on", on: "打开补帧", off: "关掉补帧"),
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
                      ("跳到12分版。", "seek position=750.0"), ("继续播访。", "play"), ("快进去。", "skip seconds=10.0"), ("会计。", "skip seconds=10.0"),
                      ("全屏幕。", "window fullscreen=true"), ("全屏全屏。", "window fullscreen=true")])
    func theSameSoundCounts(text: String, wanted: String) { #expect(found(text) == wanted) }

    /// An accent, a bad microphone, other words for it, English.
    @Test(arguments: [("播报。", "play"), ("波翻", "play"), ("战停", "pause"), ("赞定。", "pause"), ("截度", "screenshot"), ("切图", "screenshot"),
                      ("调到十分钟", "seek position=600.0"), ("后对十秒", "skip seconds=-10.0"), ("快请三十秒", "skip seconds=30.0"),
                      ("快进三十", "skip seconds=30.0"), ("往回倒二十秒", "skip seconds=-20.0"), ("打开谈幕", "danmaku on=true"),
                      ("把声音关掉", "mute on=true"), ("音量百分之六十", "volume value=60.0"), ("我想暂停一下", "pause"),
                      ("Play.", "play"), ("Pause", "pause"), ("Screen shot.", "screenshot"), ("Full screen", "window fullscreen=true"),
                      ("Next episode.", "next"), ("下一级", "next"), ("切到下一集", "next")])
    func otherWaysToSayItCount(text: String, wanted: String) { #expect(found(text) == wanted) }

    /// Each entry of the lexicon leads to its own phrase: none is hidden by another, and no key is misspelt.
    @Test func theLexiconAgreesWithItself() {
        let matcher = matcher()
        for (phrase, sayings) in CommandLexicon.sayings {
            guard let wanted = matcher.templates.first(where: { $0.isMain && $0.command.phrase == phrase })?.command else {
                Issue.record("no phrase \(phrase)")
                continue
            }
            for saying in sayings {
                let found = matcher.match(saying)
                #expect(found?.action == wanted.action && found?.arguments == wanted.arguments, "\(saying) → \(found?.phrase ?? "-"), not \(phrase)")
            }
        }
    }

    @Test(arguments: ["我们先停下来想一想", "你看这个截图", "他说下一集更好看", "静音模式怎么开", "跳到", "三十秒", "音量", "一下", "吧", "", "。",
                      "等一下", "写一下", "歇一下", "等我一下", "别暂停", "不要暂停", "别关掉", "继续说啊", "你后退一点", "快请", "快进来", "开始", "下一个",
                      "打电话", "你好", "谢谢", "好的", "可以", "知道了", "没关系", "吃饭了", "几点了", "什么"])
    func otherTalkIsLeftAlone(text: String) { #expect(found(text) == "-") }

    /// Leaving the film takes the very words, or others that are said exactly the same.
    @Test(arguments: ["下一季", "上一季", "关闭博放", "像一集", "夏衣鸡"]) func leavingNeedsTheWords(text: String) { #expect(found(text) == "-") }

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
        let key = JevChooser.options(templates).first { $0.value.templates.contains { $0.isMain && $0.command.phrase == phrase } }?.key ?? "missing"
        FakeJev.reply = (200, """
        {"answers":{"pick":{"type":"choice","choice":"\(key)","confidence":0.9,"probabilities":{"\(key)":\(likelihood)}},"holds":{"type":"noul","noul":\(holds)}}}
        """)
        return try await JevChooser(service: DecisionService(key: "test", protocols: [FakeJev.self])).choose(text, templates)
    }

    @Test func aSureAnswerCounts() async throws {
        #expect(try await choose("往后倒个二十秒吧", "倒回去五秒", likelihood: 0.95, holds: 0.97)
            == SpokenCommand(action: "skip", arguments: ["seconds": .number(-20)], phrase: "倒回去五秒"))
        #expect(try await choose("这段太无聊了往后跳一分钟", "快进", likelihood: 0.9, holds: 0.9)?.arguments == ["seconds": .number(60)])
        #expect(try await choose("倒回去看一下", "后退", likelihood: 0.9, holds: 0.7)?.arguments == ["seconds": .number(-10)])
        #expect(try await choose("放快一点", "一点五倍速", likelihood: 0.9, holds: 0.7)?.arguments == ["value": .number(1.5)])
        #expect(try await choose("放快一点用两倍", "一点五倍速", likelihood: 0.9, holds: 0.7)?.arguments == ["value": .number(2)])
        #expect(try await choose("把这个画面存下来", "截图", likelihood: 0.95, holds: 0.97)?.action == "screenshot")
    }

    @Test func aDoubtfulOneDoesNot() async throws {
        #expect(try await choose("这画面真好看", "截图", likelihood: 0.95, holds: 0.3) == nil)
        #expect(try await choose("弄一下那个", "截图", likelihood: 0.5, holds: 0.95) == nil)
    }

    @Test func leavingTheFilmIsNoOption() async {
        let names = Set(JevChooser.options(matcher().templates).values.flatMap { $0.templates.map(\.command.action) })
        #expect(names.isDisjoint(with: ["next", "previous", "close"]) && names.contains("screenshot"))
        await #expect(throws: AIProblem.unreadable) { try await choose("换一集", "下一集", likelihood: 1, holds: 1) }
    }

    /// Phrases for one wish are one option, opposite ones are not, and a place nobody named is not made up.
    @Test func eachWishIsOneOption() async throws {
        let options = JevChooser.options(matcher().templates).values.map { $0.templates.filter(\.isMain).map(\.command.phrase) }
        func together(_ one: String, _ other: String) -> Bool { options.contains { $0.contains(one) && $0.contains(other) } }
        #expect(together("快进", "快进三十秒") && together("后退", "倒回去五秒") && together("截图", "截个图") && together("关掉字幕", "关闭字幕"))
        #expect(!together("快进", "后退") && !together("一点五倍速", "恢复原速") && !together("打开字幕", "关掉字幕") && !together("大声点", "小声点"))
        #expect(!together("从头开始", "跳到十分钟") && !together("大声点", "音量调到五十"))
        #expect(try await choose("跳到精彩的地方", "跳到十分钟", likelihood: 0.95, holds: 0.95) == nil)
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

/// Jev itself, for some thousandths of a cent. Skipped unless `AROHA_REAL_JEV` names the file with the key.
private let jevKey = ProcessInfo.processInfo.environment["AROHA_REAL_JEV"]
    .flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?.trimmingCharacters(in: .whitespacesAndNewlines)

@MainActor @Suite(.enabled(if: jevKey != nil)) struct RealJevTests {
    @Test func freeTalk() async throws {
        let chooser = JevChooser(service: DecisionService(key: try #require(jevKey))), matcher = matcher()
        let cases: [(String, String?)] = [
            ("这段太无聊了往后跳一分钟", "skip"), ("刚才那句没听清倒回去看看", "skip"), ("把这个画面存下来", "screenshot"), ("这一幕帮我留个图", "screenshot"),
            ("我去上个厕所先停住", "pause"), ("好了可以接着放了", "play"), ("声音有点吵", "volume"), ("字太挡画面了去掉", "subtitles"),
            ("放快一点", "speed"), ("把屏幕铺满", "window"),
            ("这画面真好看", nil), ("他怎么又回去了", nil), ("今天晚上吃什么", nil), ("你先停下来听我说", nil), ("给我拿一下水", nil), ("我听不懂他说什么", nil),
            ("这个人是谁", nil), ("快递到了", nil),
            // Not looked at when the limits were chosen.
            ("刚刚那段我想再看一遍", "skip"), ("片头跳过去吧", "skip"), ("往回倒个半分钟", "skip"), ("太快了恢复正常", "speed"), ("用两倍速度放", "speed"),
            ("声音再大些听不清", "volume"), ("别出声", "mute"), ("把字显示出来", "subtitles"), ("这张好看存一下", "screenshot"), ("停在这里别动", "pause"),
            ("满屏的字太乱了关掉", "danmaku"), ("别全屏了", "window"),
            ("你声音小一点孩子睡了", nil), ("这个截图是谁发的", nil), ("他跑得好快", nil), ("帮我把窗户关上", nil), ("字幕组真厉害", nil), ("我先去洗澡", nil),
            ("后面还有几集", nil), ("别跑快停下", nil), ("音乐真好听", nil), ("打开门让他进来", nil),
        ]
        for (text, wanted) in cases {
            let clock = ContinuousClock(), begin = clock.now
            let command = try await chooser.choose(text, matcher.templates)
            print("JEV", command?.action == wanted ? "ok  " : "MISS", Int(begin.duration(to: clock.now) / .milliseconds(1)), "ms", text, "→", command?.phrase ?? "-")
        }
    }
}
