import Foundation
import Testing
@testable import ArohaCore
@testable import ArohaPlayer
@testable import ArohaPluginSDK

@MainActor @Suite(.serialized) struct ScriptAITests {
    /// A module that is on, whose script keeps what the last call came to.
    @MainActor private final class Module {
        let host: PluginHost
        let id = "aroha.test-ai"
        let plugin: ScriptPlugin
        private let folder: URL

        init(_ service: AIService, uses: [String] = ["chat", "transcribe"], receipt: CatalogReceipt? = nil, allowsLocal: Bool = true) async throws {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-ai-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("""
            let out = null;
            const go = (f) => { out = null; try { Promise.resolve(f()).then((v) => { out = JSON.stringify(v) ?? "nothing"; }, (e) => { out = "error: " + e.message; }); }
              catch (e) { out = "error: " + e.message; } };
            """.utf8).write(to: folder.appendingPathComponent("main.js"))
            var manifest = PluginManifest(id: id, name: "T", summary: "T", symbol: "star", tint: "#000000", kind: .script)
            manifest.requires = ["ai"]
            manifest.ai = uses
            host = PluginHost(startMarker: URL(fileURLWithPath: "/dev/null"), allowsLocalServices: allowsLocal, ai: service)
            host.registerScript(manifest, at: folder, receipt: receipt)
            await host.activate(id)
            plugin = try #require(host.instance(ScriptPlugin.self, id: id))
        }

        func start(_ call: String) { _ = plugin.jsContext?.evaluateScript("go(() => \(call))") }

        var result: String? { plugin.jsContext.flatMap { ScriptPlugin.text($0.evaluateScript("out")) } }

        func ask(_ call: String) async throws -> String {
            start(call)
            return try await answer()
        }

        func answer() async throws -> String {
            for _ in 0..<1000 {
                if let result { return result }
                try await Task.sleep(for: .milliseconds(10))
            }
            throw AIProblem.slow
        }

        func object(_ call: String) async throws -> [String: Any] {
            let text = try await ask(call)
            return try #require(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], "\(text)")
        }

        func close() {
            host.deactivate(id)
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func play(_ url: URL, duration: Double) {
        let player = PlayerModel.shared
        player.request = PlaybackRequest(url: url, title: "x")
        player.duration = duration
        player.tracks = [Track(id: 1, kind: .audio, title: "日语", language: nil, codec: nil, isExternal: false, isSelected: true, isDefault: true)]
    }

    private func stop() {
        PlayerModel.shared.request = nil
        PlayerModel.shared.tracks = []
        PlayerModel.shared.duration = 0
    }

    private let hello = "aroha.ai.chat({ messages: [{ role: \"user\", content: \"hi\" }] })"

    @Test func chat() async throws {
        let web = try await LocalWeb { _ in AIServiceTests.said("你好") }
        defer { web.stop() }
        let module = try await Module(AIServiceTests.service(web.address))
        defer { module.close() }
        #expect(try await module.object("aroha.ai.status()") as? [String: Bool] == ["chat": true, "translate": false, "transcribe": true, "local": false])
        #expect(try await module.object(hello) as? [String: String] == ["text": "你好", "finish": "stop"])
        #expect(try await module.ask("aroha.ai.chat({ messages: \"hi\" })").hasPrefix("error: ai.chat"))
        #expect(try await module.ask("aroha.ai.chat()").hasPrefix("error: ai.chat"))
        #expect(web.requests.count == 1)
    }

    /// Chosen in the settings, it takes the place of the service, which then isn't asked, whatever is filled in.
    @Test func macOSTranslatesInPlaceOfTheService() async throws {
        let web = try await LocalWeb { _ in AIServiceTests.said("你好") }
        defer { web.stop() }
        #expect(SystemTranslation.language(of: "昨日あなたを待っていました") == "ja" && SystemTranslation.language(of: "…") == nil)
        let online = try await Module(AIServiceTests.service(web.address))
        #expect(try await online.ask("aroha.ai.translate({ texts: [\"hi\"], to: \"ja\" })") == "error: 用户没有选系统翻译")
        online.close()
        var settings = AISettings()
        (settings.address, settings.key, settings.chatModel, settings.isTextLocal) = (web.address, "sk-secret", "m", true)
        let module = try await Module(AIService(settings: { [settings] in settings }))
        defer { module.close() }
        #expect(try await module.object("aroha.ai.status()") as? [String: Bool] == ["chat": false, "translate": true, "transcribe": false, "local": false])
        #expect(try await module.ask(hello).hasPrefix("error: "))
        #expect(try await module.ask("aroha.ai.translate({ texts: [], to: \"ja\" })").hasPrefix("error: ai.translate"))
        // Text in that language already needs no session.
        let same = try await module.object("aroha.ai.translate({ texts: [\"昨日あなたを待っていました\"], to: \"ja\" })")
        #expect(same["texts"] as? [String] == ["昨日あなたを待っていました"] && same["from"] as? String == "ja")
        #expect(web.requests.isEmpty)
    }

    /// Only from the official catalog, or a folder while developing. It is the user's money.
    @Test func whoGetsIt() async throws {
        let web = try await LocalWeb { _ in AIServiceTests.said("你好") }
        defer { web.stop() }
        let service = AIServiceTests.service(web.address)
        let official = CatalogReceipt(catalogSHA256: "", catalogSource: nil)
        let fromCatalog = try await Module(service, receipt: official, allowsLocal: false)
        #expect(try await fromCatalog.ask(hello).contains("你好"))
        fromCatalog.close()
        let folder = try await Module(service, allowsLocal: false)
        #expect(try await folder.ask("aroha.ai.status()").hasPrefix("error: 只有"))
        #expect(try await folder.ask(hello).hasPrefix("error: 只有"))
        folder.close()
        let onlySpeech = try await Module(service, uses: ["transcribe"])
        #expect(try await onlySpeech.object("aroha.ai.status()") as? [String: Bool] == ["chat": false, "translate": false, "transcribe": true, "local": false])
        #expect(try await onlySpeech.ask(hello).hasPrefix("error: "))
        onlySpeech.close()
        #expect(web.requests.count == 1)
    }

    @Test func aModuleKnowsWhichSpeechModelsAreHere() async throws {
        let models = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: models) }
        var settings = AISettings()
        settings.isSpeechLocal = true
        let module = try await Module(AIService(settings: { [settings] in settings }, local: LocalSpeech(folder: models)), uses: ["transcribe"])
        defer { module.close() }
        let before = try await module.object("aroha.ai.status()")
        #expect(before["transcribe"] as? Bool == true && before["local"] as? [String] == [])
        let english = try #require(LocalSpeech.models.first { $0.languages.contains("en") })
        try Data("x".utf8).write(to: models.appendingPathComponent(english.file.sha256))
        #expect(try await module.object("aroha.ai.status()")["local"] as? [String] == ["en", "ru"])
    }

    @Test func transcribeAnswersInSecondsOfTheFilm() async throws {
        let web = try await LocalWeb { _ in
            .json(["text": "一二", "segments": [["start": 0.5, "end": 2, "text": "一", "no_speech_prob": 0.9], ["start": 9.9, "end": 11, "text": "二"],
                                             ["start": 29, "end": 30, "text": "之外"]]])
        }
        defer { web.stop(); stop() }
        play(try ToneFilms.wav("script.wav", seconds: 40, loud: [30...31, 34...35]), duration: 40)
        let module = try await Module(AIServiceTests.service(web.address))
        defer { module.close() }
        let found = try await module.object("aroha.ai.transcribe({ from: 20, length: 60, language: \"ja\" })")
        #expect(found["from"] as? Double == 20 && abs((found["to"] as? Double ?? 0) - 40) < 0.05)
        #expect(found["done"] as? Bool == true && found["silent"] as? Bool == false && found["track"] as? String == "日语")
        let segments = try #require(found["segments"] as? [[String: Any]])
        #expect(segments.map { $0["text"] as? String } == ["一", "二"])
        #expect(segments[0]["start"] as? Double == 20.5 && segments[0]["end"] as? Double == 22)
        #expect(segments[0]["quiet"] as? Bool == true && segments[0]["noSpeech"] as? Double == 0.9)
        #expect(segments[1]["quiet"] as? Bool == false && segments[1]["noSpeech"] is NSNull)
        // Silence is not sent anywhere.
        let silent = try await module.object("aroha.ai.transcribe({ from: 0, length: 20 })")
        #expect(silent["silent"] as? Bool == true && silent["done"] as? Bool == false && (silent["segments"] as? [Any])?.isEmpty == true)
        #expect(web.requests.count == 1)
    }

    /// Listening again after another track was chosen must not pay for the old one a second time.
    @Test func listensToTheTrackThatIsChosenNow() async throws {
        let web = try await LocalWeb { _ in .json(["text": "", "segments": [Any]()]) }
        defer { web.stop(); stop() }
        play(try ToneFilms.wav("tracks.wav", seconds: 20, loud: [2...3]), duration: 20)
        let module = try await Module(AIServiceTests.service(web.address))
        defer { module.close() }
        func heard() async throws -> String? { try await module.object("aroha.ai.transcribe({ from: 0, length: 20 })")["track"] as? String }
        #expect(try await heard() == "日语")
        PlayerModel.shared.tracks = [("日语", false), ("英语", true)].enumerated().map { index, track in
            Track(id: index + 1, kind: .audio, title: track.0, language: nil, codec: nil, isExternal: false, isSelected: track.1, isDefault: index == 0)
        }
        #expect(try await heard() == "英语")
    }

    /// The real player opens a film whose clock doesn't begin at 0, and says so itself.
    @Test(.enabled(if: ToneFilms.ffmpeg != nil)) func goesByThePlayersClock() async throws {
        let web = try await LocalWeb { _ in .json(["text": "", "segments": [Any]()]) }
        defer { web.stop() }
        TestFilms.rehearse()
        let player = PlayerModel.shared
        player.load(PlaybackRequest(url: try ToneFilms.film("ts"), title: "x"))
        defer { player.stop() }
        #expect(await TestRoom.until(20) { player.session.started && player.duration > 0 && !player.tracks.isEmpty })
        let start = await player.property("demuxer-start-time").flatMap(Double.init)
        #expect((start ?? 0) > 1, "\(start ?? -1)")
        let module = try await Module(AIServiceTests.service(web.address))
        defer { module.close() }
        let found = try await module.object("aroha.ai.transcribe({ from: 10, length: 20 })")
        #expect(found["silent"] as? Bool == false)
        let body = try #require(web.requests.first?.body), riff = try #require(body.range(of: Data("RIFF".utf8)))
        let sound = Data(body[(riff.lowerBound + 44)...])
        let loud = sound.withUnsafeBytes { bytes in (0..<(bytes.count / 2)).first { abs(Int(bytes.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self))) > 3000 } }
        #expect(abs(10 + Double(loud ?? 0) / Double(WaveFile.rate) - 13) < 0.06)
    }

    @Test func nothingPlays() async throws {
        stop()
        let module = try await Module(AIServiceTests.service("https://a.example"))
        defer { module.close() }
        #expect(try await module.ask("aroha.ai.transcribe({ from: 0 })") == "error: 没有正在播放的影片")
    }

    @Test func anotherFilmOrCancelEndsIt() async throws {
        let web = try await LocalWeb { _ in LocalWeb.Answer(body: Data(repeating: 32, count: 100), stalls: true) }
        defer { web.stop(); stop() }
        let first = try ToneFilms.wav("one.wav", seconds: 10, loud: [1...2]), second = try ToneFilms.wav("two.wav", seconds: 10, loud: [1...2])
        play(first, duration: 10)
        let module = try await Module(AIServiceTests.service(web.address))
        defer { module.close() }
        let ends: [@MainActor () -> Void] = [{ self.play(second, duration: 10) }, { module.start("null"); module.plugin.ai?.cancel() }]
        for index in ends.indices {
            module.start(hello)
            for _ in 0..<300 where web.requests.count <= index { try await Task.sleep(for: .milliseconds(10)) }
            #expect(web.requests.count == index + 1)
            ends[index]()
            if index == 0 { #expect(try await module.answer() == "error: 已取消") }
        }
        // Still good for the next one.
        module.start(hello)
        for _ in 0..<300 where web.requests.count < 3 { try await Task.sleep(for: .milliseconds(10)) }
        module.start("aroha.ai.cancel()")
        for _ in 0..<300 where module.result != "error: 已取消" { try await Task.sleep(for: .milliseconds(10)) }
        #expect(module.result == "error: 已取消")
    }
}
