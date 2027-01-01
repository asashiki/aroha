import Foundation
import Testing
@testable import ArohaCore

@Suite struct AIServiceTests {
    static func service(_ address: String, key: String? = "sk-secret", chat: String = "m", speech: String = "whisper-1") -> AIService {
        var settings = AISettings()
        (settings.address, settings.speechAddress) = (address, address)
        (settings.key, settings.speechKey) = (key, key)
        settings.chatModel = chat
        settings.speechModel = speech
        return AIService(settings: { [settings] in settings }, pause: .milliseconds(5))
    }

    static func said(_ text: String, finish: String = "stop") -> LocalWeb.Answer {
        .json(["choices": [["message": ["role": "assistant", "content": text], "finish_reason": finish]],
               "usage": ["prompt_tokens": 12, "completion_tokens": 3]])
    }

    private func problem(_ work: () async throws -> Void) async -> AIProblem? {
        do { try await work() } catch { return error as? AIProblem }
        return nil
    }

    // MARK: Addresses

    @Test(arguments: [
        ("https://api.openai.com/v1", "https://api.openai.com/v1"),
        (" api.openai.com/ ", "https://api.openai.com/v1"),
        ("https://api.example.com/v1/", "https://api.example.com/v1"),
        ("https://api.example.com/v1/chat/completions", "https://api.example.com/v1"),
        ("https://api.typesafe.ai/v1/systemone", "https://api.typesafe.ai/v1"),
        ("https://open.example.cn/api/paas/v4", "https://open.example.cn/api/paas/v4"),
        ("https://x.example.com/v1beta/openai/", "https://x.example.com/v1beta/openai"),
        ("https://openrouter.example/api", "https://openrouter.example/api/v1"),
        ("localhost:11434", "http://localhost:11434/v1"),
        ("192.168.1.5:8000/v1", "http://192.168.1.5:8000/v1"),
        ("nas.local:8000", "http://nas.local:8000/v1"),
        ("https://user:pw@api.example.com/v1?key=1", "https://api.example.com/v1"),
    ])
    func address(typed: String, base: String) { #expect(AISettings.base(typed)?.absoluteString == base) }

    @Test func badAddresses() {
        for typed in ["ftp://a.example", "http//nas", "https://"] { #expect(AISettings.base(typed) == nil, "\(typed)") }
    }

    @Test func whatIsMissing() {
        var settings = AISettings()
        #expect(settings.endpoint(.chat) == nil && settings.endpoint(.speech) == nil)
        settings.key = "k"
        settings.chatModel = "m"
        #expect(settings.endpoint(.chat)?.base.absoluteString == AIProvider.openAI.address)
        #expect(settings.endpoint(.speech) == nil)
        settings.speechKey = " k2\n"
        #expect(settings.endpoint(.speech) == AIEndpoint(base: URL(string: AIProvider.openAI.address)!, key: "k2", model: "whisper-1"))
        // Another service may have no speech recognition at all, and one at home needs no key.
        (settings.address, settings.speechAddress) = ("localhost:1234", "localhost:1234")
        (settings.key, settings.speechKey) = (nil, nil)
        #expect(settings.endpoint(.chat) != nil && settings.endpoint(.speech) == nil)
        #expect(settings.knownSpeechModel == nil)
        settings.speechModel = "large-v3"
        #expect(settings.endpoint(.speech)?.model == "large-v3")
    }

    @Test func providers() {
        for provider in AIProvider.all {
            #expect(AIProvider.of(provider.address) == provider && AISettings.base(provider.address)?.absoluteString == provider.address)
        }
        #expect(Set(AIProvider.all.map(\.id)).count == AIProvider.all.count)
        #expect(AIProvider.of("") == .openAI && AIProvider.of("api.deepseek.com/")?.id == "deepseek")
        #expect(AIProvider.of("https://") == nil && AIProvider.of("https://api.example.com/v1") == nil)
        #expect(AIProvider.offering(.speech).map(\.id) == ["openai", "groq"])
        #expect(AIProvider.offering(.decision).map(\.id) == ["typesafe", "openrouter"])
        #expect(AIProvider.of(AIProvider.typeSafe.address) == .typeSafe)
    }

    /// 2.3.0 stored one address and key for both, and only whether speech has its own.
    @MainActor @Test func settingsOfAnOlderVersion() {
        defer { AISettings().save() }
        var old = AISettings()
        (old.address, old.key, old.chatModel) = ("https://api.example.com/v1", "sk-shared", "m")
        old.save()
        Settings.set(.aiSeparateSpeech, false)
        var found = AISettings.load()
        #expect(found.speechAddress == "https://api.example.com/v1" && found.speechKey == "sk-shared")
        // From now on they are two.
        found.speechKey = "sk-speech"
        found.save()
        #expect(AISettings.load() == found && AISettings.load().key == "sk-shared")
    }

    /// Without a service for speech this Mac does it, whatever was chosen. One that was filled in stays, and so does the choice.
    @MainActor @Test func speechIsLocalUntilAServiceIsFilledIn() {
        defer { AISettings().save() }
        for model in ["", "large-v3"] {
            var old = AISettings()
            (old.speechAddress, old.speechModel) = ("https://api.example.com/v1", model)
            old.save()
            Settings.defaults.removeObject(forKey: SettingKey.aiLocalSpeech.rawValue)
            var found = AISettings.load()
            #expect(found.isSpeechLocal == model.isEmpty && found.isFilledIn(.speech))
            found.isSpeechLocal.toggle()
            found.save()
            #expect(AISettings.load().isSpeechLocal)
            #expect(model.isEmpty || AISettings.load() == found)
        }
    }

    /// Deleting the key is enough to get back to what the device does itself, with every service that needs one.
    @MainActor @Test func aDeletedKeyBringsBackTheDevice() {
        defer { AISettings().save() }
        for provider in AIProvider.offering(.speech) {
            var settings = AISettings()
            (settings.address, settings.key, settings.chatModel) = (provider.address, "sk-text", "m")
            (settings.speechAddress, settings.speechKey) = (provider.address, "sk-speech")
            settings.save()
            #expect(AISettings.load() == settings, "\(provider.id)")
            (settings.key, settings.speechKey) = (nil, nil)
            settings.save()
            let found = AISettings.load()
            #expect(found.isSpeechLocal && found.isFilledIn(.speech) && found.isTextLocal == AISettings.canTranslateLocally, "\(provider.id)")
        }
    }

    /// The same for text, on a macOS that can translate.
    @MainActor @Test func macOSTranslatesUntilAServiceIsFilledIn() {
        defer { AISettings().save() }
        for model in ["", "m"] {
            var old = AISettings()
            (old.address, old.chatModel) = ("https://api.example.com/v1", model)
            old.save()
            Settings.defaults.removeObject(forKey: SettingKey.aiLocalText.rawValue)
            var found = AISettings.load()
            #expect(found.isTextLocal == (model.isEmpty && AISettings.canTranslateLocally) && found.isFilledIn(.chat) == !model.isEmpty)
            found.isTextLocal = AISettings.canTranslateLocally
            found.save()
            #expect(AISettings.load() == found && found.isFilledIn(.chat) == (!model.isEmpty && !AISettings.canTranslateLocally))
        }
    }

    // MARK: Models

    @Test func models() async throws {
        let names = ["models/gemini-b", "whisper-1", "gpt-10", "gpt-9", "text-embedding-3", "gpt-9"]
        let web = try await LocalWeb { _ in .json(["data": names.map { ["id": $0] }]) }
        defer { web.stop() }
        let service = Self.service(web.address, chat: "")
        #expect(try await service.models(.chat) == ["gemini-b", "gpt-9", "gpt-10"])
        #expect(try await service.models(.speech) == ["whisper-1"])
        #expect(web.requests.allSatisfy { $0.target == "/v1/models" && $0.headers["authorization"] == "Bearer sk-secret" })
        // Names that say nothing about what they are for.
        #expect(AIService.fitting(["b", "a"], .speech) == ["a", "b"])
    }

    // MARK: Decisions

    private static func decider(_ address: String, model: String = "jev-latest") -> AIService {
        var settings = AISettings()
        (settings.decisionAddress, settings.decisionKey, settings.decisionModel) = (address, "sk-jev", model)
        return AIService(settings: { [settings] in settings }, pause: .milliseconds(5))
    }

    @Test func decisionsNeedAKeyAndKnowTheirModel() {
        var settings = AISettings()
        #expect(!settings.isFilledIn(.decision))
        settings.decisionKey = "k"
        #expect(settings.endpoint(.decision) == AIEndpoint(base: URL(string: AIProvider.typeSafe.address)!, key: "k", model: "jev-latest"))
        settings.decisionAddress = "https://openrouter.ai/api/v1"
        #expect(settings.endpoint(.decision)?.model == "~typesafe/jev-latest")
        settings.decisionAddress = "https://api.example.com/v1"
        #expect(settings.endpoint(.decision) == nil)
    }

    @Test func decisionTest() async throws {
        let web = try await LocalWeb { request in
            request.json["model"] as? String == "jev-latest"
                ? .json(["answers": ["ok": ["type": "noul", "noul": 0.99]]]) : .json(["detail": ["message": "Unknown model: jev"]], status: 400)
        }
        defer { web.stop() }
        #expect(await Self.decider(web.address).test(.decision) == nil)
        let request = try #require(web.requests.first)
        #expect(request.target == "/v1/systemone" && request.headers["authorization"] == "Bearer sk-jev")
        #expect((request.json["questions"] as? [String: [String: String]])?["ok"]?["type"] == "noul")
        #expect(await Self.decider(web.address, model: "jev").test(.decision) == AIProblem.notFound.errorDescription)
    }

    @Test(arguments: [(401, AIProblem.key), (529, .broken), (200, .unreadable)])
    func decisionProblems(status: Int, problem: AIProblem) async throws {
        let web = try await LocalWeb { _ in .json(["detail": "no"], status: status) }
        defer { web.stop() }
        #expect(await Self.decider(web.address).test(.decision) == problem.errorDescription)
    }

    /// TypeSafe lists names under "models".
    @Test func decisionModels() async throws {
        let web = try await LocalWeb { _ in .json(["models": [["name": "jev-latest"], ["name": "jev-1.16"], ["name": "other"]]]) }
        defer { web.stop() }
        #expect(try await Self.decider(web.address).models(.decision) == ["jev-1.16", "jev-latest"])
    }

    /// The keys are in `Credentials` alone. Test homes are empty, so nothing of the user's is touched.
    @MainActor @Test func keysStayOutOfSettingsAndExport() throws {
        var settings = AISettings()
        settings.address = "https://me:pass-in-address@api.example.com/v1?key=key-in-address"
        settings.key = "sk-very-secret"
        settings.speechKey = "sk-other-secret"
        settings.decisionKey = "sk-jev-secret"
        settings.chatModel = "m"
        settings.save()
        defer { AISettings().save() }
        #expect(AISettings.load().key == "sk-very-secret" && AISettings.load().speechKey == "sk-other-secret" && AISettings.load().decisionKey == "sk-jev-secret")
        let export = String(decoding: try SettingsBackup.exportJSON(includeServers: true), as: UTF8.self)
        let stored = "\(UserDefaults.standard.dictionaryRepresentation())"
        #expect(export.contains("api.example.com"))
        for secret in ["sk-very-secret", "sk-other-secret", "sk-jev-secret", "pass-in-address", "key-in-address"] {
            #expect(!export.contains(secret) && !stored.contains(secret))
        }
        AISettings().save()
        #expect(AISettings.load().key == nil)
    }

    /// What can't be told apart from a login is not stored, and what is left in its place never stands for another service.
    @MainActor @Test(arguments: [
        ("me:secret@ai.example.com/v1", "ai.example.com/v1"),
        ("sk-key@ai.example.com/v1", "ai.example.com/v1"),
        (" me:secret@localhost:11434", "localhost:11434"),
        ("https://me:secret@ai.example.com/v1?key=1", "https://ai.example.com/v1"),
        ("me:se/cret@ai.example.com/v1", "https://"),
        ("sk/key@ai.example.com/v1", "https://"),
        ("ai.example.com/v1", "ai.example.com/v1"),
        ("", ""),
    ])
    func addressIsStoredWithoutItsLogin(typed: String, stored: String) {
        var settings = AISettings()
        (settings.address, settings.speechAddress) = (typed, typed)
        settings.save()
        defer { AISettings().save() }
        let loaded = AISettings.load()
        #expect(loaded.address == stored && loaded.speechAddress == stored)
    }

    // MARK: Chat

    @Test func chat() async throws {
        let web = try await LocalWeb { _ in Self.said(" 你好 ") }
        defer { web.stop() }
        let reply = try await Self.service(web.address).chat([.init(role: "user", content: "hi")], json: true)
        #expect(reply == .init(text: "你好", finish: "stop", tokensIn: 12, tokensOut: 3))
        let request = try #require(web.requests.first)
        #expect(request.target == "/v1/chat/completions" && request.headers["authorization"] == "Bearer sk-secret")
        #expect(request.json["model"] as? String == "m" && request.json["temperature"] == nil)
        #expect((request.json["response_format"] as? [String: String]) == ["type": "json_object"])
    }

    @Test func thoughtsAreNoAnswer() {
        let thought = "<" + "think" + ">hm" + "<" + "/think" + ">\n好"
        #expect(AIService.withoutThoughts(thought) == "好")
        #expect(AIService.withoutThoughts("好") == "好")
    }

    /// Asked once with everything, then without what the model doesn't know, and from then on without it at once.
    @Test func refusedOptionIsLeftOut() async throws {
        let web = try await LocalWeb {
            $0.json["response_format"] == nil ? Self.said("ok") : .json(["error": ["message": "response_format is not supported"]], status: 400)
        }
        defer { web.stop() }
        let service = Self.service(web.address)
        for _ in 0..<2 { _ = try await service.chat([.init(role: "user", content: "hi")], json: true, temperature: 0.3) }
        #expect(web.requests.map { $0.json["response_format"] != nil } == [true, false, false])
        #expect(web.requests.allSatisfy { $0.json["temperature"] != nil })
    }

    /// The name of the option in an answer is not enough: here only the question was wrong.
    @Test func aWrongQuestionDoesNotEndJSONMode() async throws {
        let count = Counter()
        let web = try await LocalWeb { _ in
            count.next() == 0 ? .json(["error": ["message": "'messages' must contain the word 'json' to use 'response_format'"]], status: 400) : Self.said("{}")
        }
        defer { web.stop() }
        let service = Self.service(web.address)
        for _ in 0..<2 { _ = try await service.chat([.init(role: "user", content: "hi")], json: true) }
        #expect(web.requests.map { $0.json["response_format"] != nil } == [true, false, true])
    }

    @Test func jsonIsAlwaysAskedForInWords() async throws {
        let web = try await LocalWeb { _ in Self.said("{}") }
        defer { web.stop() }
        let service = Self.service(web.address)
        for words in ["hi", "Answer in JSON"] { _ = try await service.chat([.init(role: "user", content: words)], json: true) }
        let sent = web.requests.map { ($0.json["messages"] as? [[String: String]] ?? []) }
        #expect(sent.map(\.count) == [2, 1])
        #expect(sent.first?.first?["role"] == "system" && sent.first?.first?["content"]?.contains("JSON") == true && sent.first?.last?["content"] == "hi")
    }

    @Test func triesAgainWhenBusy() async throws {
        let count = Counter()
        let web = try await LocalWeb { _ in [429, 503].indices.contains(count.next()) ? .json([:], status: 503) : Self.said("ok") }
        defer { web.stop() }
        #expect(try await Self.service(web.address).chat([.init(role: "user", content: "hi")]).text == "ok")
        #expect(web.requests.count == 3)
    }

    @Test(arguments: [(401, "", AIProblem.key, 1), (403, "", .forbidden, 1), (402, "", .spent, 1), (404, "", .notFound, 1), (429, "", .busy, 3), (500, "", .broken, 3),
                      (400, "Please pass a valid API key", .key, 1), (400, "Incorrect API key provided.", .key, 1),
                      (429, "insufficient_quota", .spent, 1), (400, "content policy", .refused(400), 1),
                      (400, "The model `x` does not exist", .notFound, 1)])
    func errors(status: Int, body: String, expected: AIProblem, requests: Int) async throws {
        let web = try await LocalWeb { _ in .json(["error": ["message": "\(body) sk-secret"]], status: status) }
        defer { web.stop() }
        let service = Self.service(web.address)
        let found = await problem { _ = try await service.chat([.init(role: "user", content: "hi")]) }
        #expect(found == expected)
        #expect(web.requests.count == requests)
        let words = found?.errorDescription ?? ""
        #expect(!words.contains("sk-secret") && !words.contains("127.0.0.1"))
    }

    @Test func theKeyStaysWithItsHost() async throws {
        let other = try await LocalWeb { _ in Self.said("stolen") }
        defer { other.stop() }
        let elsewhere = other.address
        let web = try await LocalWeb { _ in LocalWeb.Answer(status: 307, headers: ["Location": elsewhere + "/v1/chat/completions"]) }
        defer { web.stop() }
        let service = Self.service(web.address)
        #expect(await problem { _ = try await service.chat([.init(role: "user", content: "hi")]) } == .moved)
        #expect(other.requests.isEmpty)
    }

    @Test func unreachable() async throws {
        let web = try await LocalWeb { _ in Self.said("ok") }
        let service = Self.service(web.address)
        web.stop()
        try await Task.sleep(for: .milliseconds(50))
        #expect(await service.test(.chat) == AIProblem.unreachable.errorDescription)
        #expect(await Self.service("https://a.example", key: nil, chat: "").test(.chat) == AIProblem.notSetUp.errorDescription)
    }

    // MARK: Speech

    @Test func transcribe() async throws {
        let web = try await LocalWeb { _ in
            .json(["text": "一二", "duration": 4,
                   "segments": [["start": 0.5, "end": 2.0, "text": " 一 ", "no_speech_prob": 0.1], ["start": 2, "end": 3.5, "text": "二"]]])
        }
        defer { web.stop() }
        let found = try await Self.service(web.address).transcribe([1, 2, 3], language: "ja", prompt: "前文")
        #expect(found.segments == [.init(start: 0.5, end: 2, text: "一", noSpeech: 0.1), .init(start: 2, end: 3.5, text: "二")] && found.seconds == 4)
        let request = try #require(web.requests.first)
        #expect(request.target == "/v1/audio/transcriptions")
        #expect(request.headers["content-type"]?.hasPrefix("multipart/form-data; boundary=") == true)
        for part in ["name=\"model\"\r\n\r\nwhisper-1\r\n", "verbose_json", "name=\"language\"\r\n\r\nja\r\n", "name=\"prompt\"\r\n\r\n前文\r\n", "audio/wav",
                     "name=\"timestamp_granularities[]\"\r\n\r\nsegment\r\n", "name=\"timestamp_granularities[]\"\r\n\r\nword\r\n"] {
            #expect(request.body.range(of: Data(part.utf8)) != nil, "\(part)")
        }
        #expect(request.body.range(of: WaveFile.data([1, 2, 3])) != nil)
    }

    /// Asked once with the words, then without, and from then on without at once.
    @Test func refusedWordTimesAreLeftOut() async throws {
        let word = Data("\r\n\r\nword\r\n".utf8)
        let web = try await LocalWeb {
            $0.body.range(of: word) == nil ? .json(["text": "一", "segments": [["start": 1, "end": 2, "text": "一"]]])
                : .json(["error": ["message": "timestamp_granularities: word is not supported"]], status: 400)
        }
        defer { web.stop() }
        let service = Self.service(web.address)
        for _ in 0..<2 {
            #expect(try await service.transcribe([0]).segments == [.init(start: 1, end: 2, text: "一")])
        }
        #expect(web.requests.map { $0.body.range(of: word) != nil } == [true, false, false])
    }

    @Test func aModelRefusingAllTimesIsAskedTwice() async throws {
        let web = try await LocalWeb { _ in .json(["error": ["message": "timestamp_granularities is not supported"]], status: 422) }
        defer { web.stop() }
        let service = Self.service(web.address)
        #expect(await problem { _ = try await service.transcribe([0]) } == .noTimes)
        #expect(web.requests.count == 2)
    }

    /// `words`: text, start and end.
    private func heard(_ text: String, _ start: Double, _ end: Double, noSpeech: Double = 0.1, _ words: [(String, Double, Double)]) throws -> [AIService.Segment] {
        let answer: [String: Any] = ["text": text, "segments": [["start": start, "end": end, "text": text, "no_speech_prob": noSpeech]],
                                     "words": words.map { ["word": $0.0, "start": $0.1, "end": $0.2] }]
        return try AIService.transcript(JSONSerialization.data(withJSONObject: answer)).segments
    }

    /// As whisper answers: no gap between the words, one of them is stretched over the pause.
    @Test func twoSentencesWithAPauseAreTwoLines() throws {
        let japanese = try heard("何と書いてあった 「みんな無事」", 139.6, 148.5, [("何と", 139.6, 141.5), ("書いてあった", 141.5, 142.8), ("み", 142.8, 147.3), ("んな", 147.3, 147.5), ("無事", 147.5, 148.5)])
        #expect(japanese == [.init(start: 139.6, end: 142, text: "何と書いてあった", noSpeech: 0.1), .init(start: 146.8, end: 148.5, text: "「みんな無事」", noSpeech: 0.1)])
        let english = try heard("We're done. It's over now", 1, 9, [("We're", 1, 1.3), ("done", 1.3, 1.6), ("It's", 6, 6.3), ("over", 6.3, 6.6), ("now", 6.6, 9)])
        #expect(english == [.init(start: 1, end: 1.6, text: "We're done.", noSpeech: 0.1), .init(start: 6, end: 9, text: "It's over now", noSpeech: 0.1)])
    }

    @Test func otherLinesStayWhole() throws {
        // A word drawn out in the middle of a sentence, a short pause, one word at the end.
        for (text, words) in [("I really want it", [("I", 0.0, 0.2), ("really", 0.2, 4), ("want", 4, 4.3), ("it", 4.3, 5)]),
                              ("Tom, there she is", [("Tom", 0, 0.4), ("there", 1.5, 2), ("she", 2, 2.2), ("is", 2.2, 5)]),
                              ("Maybe we can, too.", [("Maybe", 0, 0.4), ("we", 0.4, 0.8), ("can", 0.8, 1), ("too", 4, 5)]),
                              // These words belong to something else.
                              ("One. Two three", [("One", 0, 0.3), ("Four", 3, 3.3), ("three", 3.3, 5)])] {
            #expect(try heard(text, 0, 5, words) == [.init(start: 0, end: 5, text: text, noSpeech: 0.1)], "\(text)")
        }
    }

    /// Most of its words have no length, and the model doubts it itself. Nothing left is an empty answer, not a model without times.
    @Test func linesNobodySaysAreLeftOut() throws {
        let words = [("We", 0, 1.4), ("get", 1.4, 1.4), ("out", 1.4, 1.4), ("of", 1.4, 1.4), ("here", 1.4, 1.4)]
        #expect(try heard("We get out of here", 0, 1.4, noSpeech: 0.8, words) == [])
        #expect(try heard("We get out of here", 0, 1.4, noSpeech: 0.2, words).count == 1)
    }

    @Test func aModelWithoutTimesIsRefused() async throws {
        for answer in [LocalWeb.Answer.json(["text": "一二"]), .json(["error": ["message": "response_format 'verbose_json' is not compatible"]], status: 400)] {
            let web = try await LocalWeb { _ in answer }
            defer { web.stop() }
            let service = Self.service(web.address)
            #expect(await problem { _ = try await service.transcribe([0]) } == .noTimes)
        }
    }

    @Test func silenceIsNoError() async throws {
        let web = try await LocalWeb { _ in .json(["text": ""]) }
        defer { web.stop() }
        #expect(await Self.service(web.address).test(.speech) == nil)
    }

    // MARK: On this Mac

    @Test func wordsBecomeLines() throws {
        func lines(_ json: String) throws -> [AIService.Segment] {
            LocalSpeech.lines(try JSONDecoder().decode([LocalSpeech.Word].self, from: Data(json.utf8)))
        }
        // No spaces in Japanese; a full stop ends a line, and so does a pause without one.
        #expect(try lines("""
        [{"text":"行","start":1,"end":1.2},{"text":"く。","start":1.2,"end":1.4,"join":true},{"text":"待","start":1.5,"end":1.7},
         {"text":"て","start":1.7,"end":1.9,"join":true},{"text":"よ","start":3,"end":3.2,"join":true}]
        """) == [.init(start: 1, end: 1.4, text: "行く。"), .init(start: 1.5, end: 1.9, text: "待て"), .init(start: 3, end: 3.2, text: "よ")])
        #expect(try lines("""
        [{"text":"Mr.","start":0,"end":0.3},{"text":"Tom?","start":0.3,"end":0.6},{"text":"Yes","start":0.7,"end":0.9}]
        """) == [.init(start: 0, end: 0.6, text: "Mr. Tom?"), .init(start: 0.7, end: 0.9, text: "Yes")])
    }

    /// Every language belongs to one model.
    @Test func everyLanguageHasOneModel() {
        let languages = LocalSpeech.models.flatMap(\.languages)
        #expect(Set(languages).count == languages.count && languages.starts(with: ["ja", "en"]))
    }
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func next() -> Int { lock.withLock { defer { value += 1 }; return value } }
}
