import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaDanmaku
@testable import ArohaPlayer
@testable import ArohaPlugins

/// With a real AI service, which costs money. Skipped unless `AROHA_REAL_AI` names a JSON file that says what to do:
/// `address`, `chat`, `speech` (models; "local" for speech: this Mac, free), `out` (folder for what came back), and for each check its film:
/// `translate: { film, subtitle, target, danmaku: [text] }`, `transcribe: { film, language, from }`, `connect: { keyFile }`.
/// The address can be a local relay that knows the key; only `connect` reads one itself.
private struct Plan: Decodable {
    struct Translate: Decodable { var film: String, subtitle: String, target: String, danmaku: [String] }
    struct Transcribe: Decodable { var film: String, language: String, from: Double }
    struct Connect: Decodable { var keyFile: String }
    var address: String, chat: String, speech: String, out: String
    var translate: Translate?
    var transcribe: Transcribe?
    var connect: Connect?

    static let given = ProcessInfo.processInfo.environment["AROHA_REAL_AI"]
        .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }.flatMap { try? JSONDecoder().decode(Plan.self, from: $0) }

    func service(key: String? = nil, address: String? = nil) -> AIService {
        var settings = AISettings()
        settings.address = address ?? self.address
        settings.speechAddress = settings.address
        (settings.key, settings.speechKey) = (key, key)
        settings.chatModel = chat
        settings.speechModel = speech
        settings.isSpeechLocal = speech == "local"
        return AIService(settings: { [settings] in settings }, local: LocalSpeech(folder: URL(fileURLWithPath: out).appendingPathComponent("models")))
    }

    func write(_ name: String, _ object: Any) throws {
        try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: out).appendingPathComponent(name))
    }
}

@MainActor @Suite(.serialized, .enabled(if: Plan.given != nil)) struct RealAITests {
    private let model = PlayerModel.shared

    private func play(_ film: String, _ subtitle: String? = nil, from: Double = 0) async throws {
        TestFilms.rehearse()
        model.stop()
        var request = PlaybackRequest(url: URL(fileURLWithPath: film), title: "Film")
        request.startPosition = from
        if let subtitle { request.externalSubtitles = [ExternalTrack(kind: .subtitle, url: URL(fileURLWithPath: subtitle), title: "Source")] }
        model.load(request)
        try #require(await TestRoom.until(20) { model.session.started && (subtitle == nil || model.tracks.contains { $0.kind == .subtitle }) })
        model._setPaused(true)
    }

    private func made(_ prefix: String) async throws -> [[String: Any]] {
        // The last of the versions that were given in quick succession.
        try await Task.sleep(for: .milliseconds(1300))
        let track = try #require(model.tracks.first { $0.kind == .subtitle && $0.title?.hasPrefix(prefix) == true })
        return try await model.subtitleCues(track.id).map { ["start": $0.start, "end": $0.end, "text": $0.text, "note": $0.note ?? ""] }
    }

    @Test(.enabled(if: Plan.given?.translate != nil)) func translate() async throws {
        let plan = try #require(Plan.given), wish = try #require(plan.translate)
        try await play(wish.film, wish.subtitle)
        defer { model.stop(); DanmakuStore.shared.stop() }
        DanmakuStore.shared.setComments(wish.danmaku.enumerated().map { DanmakuComment(id: $0.offset, time: Double($0.offset), mode: 1, color: 0, text: $0.element) })
        let module = try await OfficialModule("subtitle-translate", ai: plan.service(), root: OfficialModule.root())
        defer { module.end() }
        try #require(await TestRoom.until(5) { !module.parts.isEmpty })
        try module.tap("翻译成", wish.target)
        try module.tap("双语", "true")
        if !wish.danmaku.isEmpty { try module.tap("同时翻译弹幕", "true") }
        let clock = ContinuousClock(), begin = clock.now
        try module.tap("翻译")
        try #require(await TestRoom.until(120) { model.tracks.contains { $0.title?.hasSuffix("双语") == true } || module.words.contains("重新翻译") }, "\(module.words)")
        let first = begin.duration(to: clock.now) / .seconds(1)
        try #require(await module.finish(600))
        try plan.write("translated.json", ["first": first, "all": begin.duration(to: clock.now) / .seconds(1), "panel": module.words,
                                           "danmaku": DanmakuStore.shared.comments.map(\.text),
                                           "cues": try await made(try #require(model.tracks.first { $0.title?.hasSuffix("双语") == true }?.title))])
    }

    @Test(.enabled(if: Plan.given?.transcribe != nil)) func transcribe() async throws {
        let plan = try #require(Plan.given), wish = try #require(plan.transcribe)
        try await play(wish.film, from: wish.from)
        defer { model.stop() }
        let module = try await OfficialModule("speech-subtitles", ai: plan.service(), root: OfficialModule.root())
        defer { module.end() }
        try #require(await TestRoom.until(5) { !module.parts.isEmpty })
        if !wish.language.isEmpty { try module.tap("对白语言", wish.language) }
        let clock = ContinuousClock(), begin = clock.now
        try module.tap("识别")
        try #require(await TestRoom.until(200) { model.tracks.contains { $0.title?.hasSuffix("语音识别") == true } || module.words.contains("重新识别") }, "\(module.words)")
        let first = begin.duration(to: clock.now) / .seconds(1)
        try #require(await module.finish(900))
        let title = model.tracks.compactMap(\.title).first { $0.hasSuffix("语音识别") }
        try plan.write("transcribed.json", ["first": first, "all": begin.duration(to: clock.now) / .seconds(1), "panel": module.words, "title": title ?? "",
                                            "cues": title == nil ? [] : try await made(try #require(title))])
    }

    /// What 测试连接 in the settings does, straight to the service.
    @Test(.enabled(if: Plan.given?.connect != nil)) func connect() async throws {
        let plan = try #require(Plan.given), wish = try #require(plan.connect)
        let key = try String(contentsOfFile: wish.keyFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        let service = plan.service(key: key, address: "")
        let chat = await service.test(.chat), speech = await service.test(.speech)
        let wrong = await plan.service(key: "sk-wrong", address: "").test(.chat)
        try plan.write("connected.json", ["chat": chat ?? "ok", "speech": speech ?? "ok", "wrong key": wrong ?? "ok"])
    }
}
