import Foundation
import JavaScriptCore
import Testing
@testable import ArohaCore
@testable import ArohaDanmaku
@testable import ArohaDesign
@testable import ArohaPlayer
@testable import ArohaPlugins
@testable import ArohaPluginSDK

/// One of the modules in `modules/`, as it is, in the real runtime. The panel is used as a viewer would.
@MainActor final class OfficialModule {
    let host: PluginHost
    let id: String
    let script: ScriptPlugin
    let page: ScriptPage
    private let root: URL

    /// `root`: keeps the cache from one launch to the next.
    init(_ name: String, ai: AIService, root: URL) async throws {
        self.root = root
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../modules/\(name).arohaplugin", isDirectory: true).standardizedFileURL
        let manifest = try JSONDecoder().decode(PluginManifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json")))
        id = manifest.id
        host = PluginHost(startMarker: root.appendingPathComponent("starting"), allowsLocalServices: true, ai: ai,
                          caches: root.appendingPathComponent("caches", isDirectory: true))
        host.danmaku = DanmakuStore.shared
        #expect(AppInfo.current.unsupportedReason(manifest) == nil)
        host.registerScript(manifest, at: folder, receipt: nil)
        await host.activate(id)
        script = try #require(host.instance(ScriptPlugin.self, id: id))
        #expect(script.lastError == nil)
        page = try #require(script.panel)
        page.appear(width: 0)
    }

    static func root() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent("aroha-official-\(UUID().uuidString)", isDirectory: true) }

    var parts: [PagePart] {
        func all(_ parts: [PagePart]) -> [PagePart] { parts.flatMap { [$0] + all($0.children ?? []) } }
        return all(page.content?.parts ?? [])
    }
    var words: String { parts.flatMap { [$0.title, $0.text] }.compactMap(\.self).joined(separator: "|") + (page.error.map { "!" + $0 } ?? "") }

    func tap(_ title: String, _ value: String? = nil) throws {
        let part = try #require(parts.first { $0.title == title }, "\(title) is not in \(words)")
        page.send(try #require(page.content).revision, try #require(part.onTap ?? part.onChange), value)
    }

    func finish(_ seconds: Double = 30) async -> Bool {
        await TestRoom.until(seconds) { !self.parts.contains { $0.title == "取消" } }
    }

    /// `settings` go with it, so that one test doesn't set up the next.
    func end(settings: Bool = true) {
        host.deactivate(id)
        guard settings else { return }
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("plugin.\(id).") { UserDefaults.standard.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: root)
    }
}

/// 字幕翻译 and 语音识别字幕 from the click to the track in the list, against an AI service on this Mac.
@MainActor @Suite(.serialized) struct SubtitleModulesTests {
    private let model = PlayerModel.shared

    private func play(_ url: URL, _ subtitle: String? = nil) async throws {
        TestFilms.rehearse()
        model.stop()
        var request = PlaybackRequest(url: url, title: "Film")
        if let subtitle {
            request.externalSubtitles = [ExternalTrack(kind: .subtitle, url: Bundle.fixture("modules.srt", subtitle), title: "English", language: "en")]
        }
        model.load(request)
        try #require(await TestRoom.until(20) { model.session.started && (subtitle == nil || model.tracks.contains { $0.kind == .subtitle }) })
        model._setPaused(true)
    }

    private func track(_ title: String) -> Track? { model.tracks.first { $0.kind == .subtitle && $0.title == title } }

    /// Leaves out line 5 the first time, as models do.
    nonisolated private static func translate(_ request: LocalWeb.Request, _ count: Counter) -> LocalWeb.Answer {
        guard let body = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any], let messages = body["messages"] as? [[String: Any]],
              let content = messages.last?["content"] as? String,
              let lines = (try? JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])?["lines"] as? [String: String] else {
            return .json(["error": "?"], status: 400)
        }
        var answer = lines.mapValues { "译文" + $0.filter(\.isNumber) }
        if count.next() == 0 { answer["5"] = nil }
        let text = String(decoding: (try? JSONSerialization.data(withJSONObject: ["lines": answer])) ?? Data(), as: UTF8.self)
        return AIServiceTests.said(text)
    }

    @Test func translationFromTheClickToTheTrack() async throws {
        let srt = (0..<24).map { "\($0 + 1)\n00:00:\(String(format: "%02d", $0)),250 --> 00:00:\(String(format: "%02d", $0)),900\nLine number \($0) here\n" }
        let count = Counter()
        let web = try await LocalWeb { Self.translate($0, count) }
        defer { web.stop() }
        try await play(try GeneratedSubtitlesTests.film(), srt.joined(separator: "\n"))
        defer { model.stop(); DanmakuStore.shared.stop() }
        DanmakuStore.shared.setComments([DanmakuComment(id: 1, time: 1, mode: 1, color: 0, text: "すごい1"), DanmakuComment(id: 2, time: 2, mode: 1, color: 0, text: "233")])

        let root = OfficialModule.root()
        var module = try await OfficialModule("subtitle-translate", ai: AIServiceTests.service(web.address), root: root)
        try #require(await TestRoom.until(5) { !module.parts.isEmpty })
        try module.tap("双语", "true")
        try module.tap("同时翻译弹幕", "true")
        try module.tap("翻译")
        try #require(await module.finish())
        #expect(module.words.contains("重新翻译"), "\(module.words)")
        try #require(await TestRoom.until(5) { model.selectedSubtitle?.title == "简体中文 · 双语" })
        #expect(DanmakuStore.shared.comments.map(\.text) == ["译文1", "233"])
        // The last of the versions that were given in quick succession.
        try await Task.sleep(for: .milliseconds(1300))
        let made = try await model.subtitleCues(try #require(model.selectedSubtitle).id)
        #expect(made.map(\.text) == (0..<24).map { "译文\($0)" })
        let starts: [Int] = made.map { Int(($0.start * 1000).rounded()) }, ends: [Int] = made.map { Int(($0.end * 1000).rounded()) }
        let seconds: [Int] = (0..<24).map { $0 * 1000 }
        #expect(starts == seconds.map { $0 + 250 })
        #expect(ends == seconds.map { $0 + 900 })

        // The app is started again: nothing is asked, the track is there.
        let asked = web.requests.count
        module.end(settings: false)
        #expect(await TestRoom.until(5) { track("简体中文 · 双语") == nil })
        #expect(DanmakuStore.shared.comments.first?.text == "すごい1")
        module = try await OfficialModule("subtitle-translate", ai: AIServiceTests.service(web.address), root: root)
        defer { module.end() }
        try await play(try GeneratedSubtitlesTests.film(), srt.joined(separator: "\n"))
        // Shown again, as the viewer left it.
        #expect(await TestRoom.until(8) { model.selectedSubtitle?.title == "简体中文 · 双语" })
        #expect(web.requests.count == asked)
        #expect(module.script.lastError == nil)
    }

    @Test func speechFromTheClickToTheTrack() async throws {
        let count = Counter()
        let web = try await LocalWeb { _ in
            // The first stretch has a line, the second one says the same and another.
            count.next() == 0
                ? .json(["text": "x", "duration": 60, "segments": [["start": 5, "end": 6.5, "text": "はじめまして", "no_speech_prob": 0.01]]])
                : .json(["text": "x", "duration": 30, "segments": [["start": 10, "end": 11, "text": "さようなら", "no_speech_prob": 0.01]]])
        }
        defer { web.stop() }
        try await play(try ToneFilms.wav("speech.wav", seconds: 90, loud: [5...6.5, 30...31, 58...62, 70...75]))
        defer { model.stop() }
        let module = try await OfficialModule("speech-subtitles", ai: AIServiceTests.service(web.address), root: OfficialModule.root())
        defer { module.end() }
        try #require(await TestRoom.until(5) { !module.parts.isEmpty })
        try module.tap("识别")
        try #require(await module.finish())
        #expect(module.words.contains("重新识别"), "\(module.words)")
        try #require(await TestRoom.until(5) { model.selectedSubtitle?.title == "日语 · 语音识别" })
        try await Task.sleep(for: .milliseconds(1300))
        let made = try await model.subtitleCues(try #require(model.selectedSubtitle).id)
        #expect(made.map(\.text) == ["はじめまして", "さようなら"])
        #expect(made.first?.start == 5)
        #expect(web.requests.count == 2)
        #expect(module.script.lastError == nil)

        // What was heard can be translated like any other subtitle.
        #expect(await module.script.value("aroha.subtitles.list().map((t) => t.text)") == "[true]")
    }
}
