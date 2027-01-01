import Foundation

/// The AI services chosen under 设置 → AI 服务: one for text (translating), one for speech recognition, which has to
/// return times, and one for decisions (Jev). The first two are any address that speaks OpenAI's interface, and for
/// speech also this Mac itself.
///
/// Nothing here hands out the address or the key, and no error names them.
public final class AIService: Sendable {
    public static let shared = AIService()

    public enum Use: String, Sendable, CaseIterable { case chat, speech, decision }

    public struct Message: Codable, Sendable, Equatable {
        public var role: String
        public var content: String
        public init(role: String, content: String) { self.role = role; self.content = content }
    }

    public struct Reply: Sendable, Equatable {
        public var text: String
        /// "stop", "length" when it was cut off, or whatever else the service said.
        public var finish: String
        /// Tokens as the service counted them, nil when it doesn't say.
        public var tokensIn: Int?
        public var tokensOut: Int?
    }

    public struct Segment: Sendable, Equatable {
        /// Seconds from the start of the uploaded sound.
        public var start: Double
        public var end: Double
        public var text: String
        /// How likely this is no speech at all, 0–1.
        public var noSpeech: Double?
        public init(start: Double, end: Double, text: String, noSpeech: Double? = nil) {
            self.start = start; self.end = end; self.text = text; self.noSpeech = noSpeech
        }
    }

    public struct Transcript: Sendable, Equatable {
        public var segments: [Segment]
        /// Sound as the service counted it, nil when it doesn't say.
        public var seconds: Double?
        /// How surely each language was heard so far; for the next stretch of the same film. Only from this Mac.
        public var spoken: [String: Double] = [:]
    }

    private let settings: @Sendable () -> AISettings
    private let session: URLSession
    /// Wait before the first retry; the second waits three times as long.
    private let pause: Duration
    private let refused = Refusals()
    private let local: LocalSpeech

    /// `settings`: read anew for every request. A check hands in its own and touches nothing of the user's.
    public init(settings: @escaping @Sendable () -> AISettings = { AISettings.load() }, pause: Duration = .seconds(2), local: LocalSpeech = .shared) {
        self.settings = settings
        self.pause = pause
        self.local = local
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForResource = 900
        configuration.httpMaximumConnectionsPerHost = 8
        session = URLSession(configuration: configuration)
    }

    /// Is everything filled in? Says nothing about whether it works. The Mac's own recognition is always ready.
    public func isReady(_ use: Use) -> Bool { settings().isFilledIn(use) }

    /// Text goes to the translation of macOS and not to a service.
    public var translatesLocally: Bool { settings().isTextLocal }

    /// The languages whose speech can be recognised on the device without a download. nil: a service does it.
    public var localLanguages: [String]? { settings().isSpeechLocal ? local.languages : nil }

    /// 0...1 while the Mac's own recognition downloads a model.
    public var speechDownload: Double? { local.download }

    // MARK: Chat

    /// `json`: ask for one JSON object. A service that doesn't know this, or a temperature, is asked without it, and not
    /// asked with it again.
    public func chat(_ messages: [Message], json: Bool = false, temperature: Double? = nil, timeout: Double = 120) async throws -> Reply {
        let settings = settings()
        guard settings.isFilledIn(.chat), let endpoint = settings.endpoint(.chat) else { throw AIProblem.notSetUp }
        var extras: Set<String> = []
        if json { extras.insert("response_format") }
        if temperature != nil { extras.insert("temperature") }
        extras.subtract(refused.of(endpoint))
        let list = (json ? Self.askingForJSON(messages) : messages).map { ["role": $0.role, "content": $0.content] }
        var unsupported: Set<String> = []
        while true {
            var body: [String: Any] = ["model": endpoint.model, "messages": list]
            if extras.contains("response_format") { body["response_format"] = ["type": "json_object"] }
            if extras.contains("temperature") { body["temperature"] = temperature }
            var request = endpoint.request("chat/completions", timeout: timeout)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, status) = try await send(request)
            if status == 400 || status == 422, !extras.isEmpty {
                let answer = String(decoding: data.prefix(4000), as: UTF8.self)
                let named = extras.filter(answer.contains)
                extras.subtract(named.isEmpty ? extras : named)
                // The same names also come up when only the question was wrong.
                if answer.contains(/(?i)unsupported|not support|unknown|unrecogni[sz]ed|not permitted/) { unsupported.formUnion(named) }
                continue
            }
            try Self.check(status, data)
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let choice = (object["choices"] as? [[String: Any]])?.first,
                  let message = choice["message"] as? [String: Any] else { throw AIProblem.unreadable }
            refused.add(unsupported, endpoint)
            let usage = object["usage"] as? [String: Any]
            return Reply(text: Self.withoutThoughts(message["content"] as? String ?? ""), finish: choice["finish_reason"] as? String ?? "stop",
                         tokensIn: (usage?["prompt_tokens"] as? NSNumber)?.intValue, tokensOut: (usage?["completion_tokens"] as? NSNumber)?.intValue)
        }
    }

    /// OpenAI turns JSON mode down unless a message says "JSON".
    private static func askingForJSON(_ messages: [Message]) -> [Message] {
        guard !messages.contains(where: { $0.content.localizedCaseInsensitiveContains("json") }) else { return messages }
        return [Message(role: "system", content: "Answer with a single JSON object.")] + messages
    }

    /// Models run at home often put their thinking in front of the answer.
    static func withoutThoughts(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let open = "<" + "think" + ">", close = "<" + "/think" + ">"
        guard trimmed.hasPrefix(open), let end = trimmed.range(of: close) else { return trimmed }
        return trimmed[end.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Speech

    /// `samples`: 16 kHz, at most 25 MB as a file, which is what OpenAI takes. `language`: ISO 639-1, nil to find out.
    /// `spoken`: what the stretch before came to.
    public func transcribe(_ samples: [Int16], language: String? = nil, prompt: String? = nil, spoken: [String: Double] = [:],
                           timeout: Double = 300) async throws -> Transcript {
        let settings = settings()
        if settings.isSpeechLocal { return try await local.transcribe(samples, language: language, spoken: spoken) }
        guard let endpoint = settings.endpoint(.speech) else { throw AIProblem.notSetUp }
        let wav = WaveFile.data(samples)
        guard wav.count < 25_000_000 else { throw AIProblem.tooLarge }
        // Asked for the words too, whisper puts the segments where they are spoken. Without, they are seconds off.
        var words = !refused.of(endpoint).contains("word")
        let mayRefuse = words
        while true {
            let boundary = "aroha-\(UUID().uuidString)"
            var body = Data(capacity: wav.count + 2048)
            func field(_ name: String, _ value: String) {
                body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
            }
            field("model", endpoint.model)
            field("response_format", "verbose_json")
            field("timestamp_granularities[]", "segment")
            if words { field("timestamp_granularities[]", "word") }
            if let language, !language.isEmpty { field("language", language) }
            if let prompt, !prompt.isEmpty { field("prompt", prompt) }
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8)
            body += wav
            body += Data("\r\n--\(boundary)--\r\n".utf8)

            var request = endpoint.request("audio/transcriptions", timeout: timeout)
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
            let (data, status) = try await send(request)
            if status == 400 || status == 422 {
                let answer = String(decoding: data.prefix(4000), as: UTF8.self)
                if words, answer.contains("timestamp_granularities") {
                    words = false
                    continue
                }
                // What the models without times answer.
                if answer.contains(/response_format|verbose_json|timestamp_granularities/) { throw AIProblem.noTimes }
            }
            try Self.check(status, data)
            let found = try Self.transcript(data)
            if mayRefuse, !words { refused.add(["word"], endpoint) }
            return found
        }
    }

    static func transcript(_ data: Data) throws -> Transcript {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIProblem.unreadable }
        let counted = (object["usage"] as? [String: Any])?["seconds"] ?? object["duration"]
        // Some send the duration as text.
        let seconds = (counted as? NSNumber)?.doubleValue ?? (counted as? String).flatMap(Double.init)
        let whole = (object["text"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let list = object["segments"] as? [[String: Any]] else {
            guard let whole else { throw AIProblem.unreadable }
            if whole.isEmpty { return Transcript(segments: [], seconds: seconds) }
            throw AIProblem.noTimes
        }
        let all = list.compactMap { entry -> Segment? in
            guard let start = (entry["start"] as? NSNumber)?.doubleValue, let end = (entry["end"] as? NSNumber)?.doubleValue,
                  start.isFinite, end.isFinite, start >= 0, let text = entry["text"] as? String else { return nil }
            return Segment(start: start, end: end, text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                           noSpeech: (entry["no_speech_prob"] as? NSNumber)?.doubleValue)
        }
        if all.isEmpty, whole?.isEmpty == false { throw AIProblem.noTimes }
        let words = (object["words"] as? [[String: Any]] ?? []).compactMap(SpeechPauses.Word.init)
        let found = SpeechPauses.split(all, at: words).filter { $0.end > $0.start }
        return Transcript(segments: found, seconds: seconds)
    }

    // MARK: Decisions

    public struct Decision: Sendable, Equatable {
        /// The key of the option picked, and how likely it is, 0–1.
        public var choice: String
        public var likelihood: Double
        /// How likely `condition` holds, 0–1.
        public var condition: Double
    }

    /// Picks one of `options`: key and description. `condition`: a yes-or-no question about `state`, asked along with it,
    /// because a choice is made even when nothing fits. Somebody waits for the answer, so it is asked only once.
    public func choose(_ state: [String: String], question: String, options: [String: String], condition: String) async throws -> Decision {
        let answers = try await decide(state, ["pick": ["type": "choice", "instructions": question, "criteria": options],
                                               "holds": ["type": "noul", "instructions": condition]], timeout: 5, retries: false)
        guard let pick = answers["pick"] as? [String: Any], let choice = pick["choice"] as? String, options[choice] != nil,
              let condition = ((answers["holds"] as? [String: Any])?["noul"] as? NSNumber)?.doubleValue else { throw AIProblem.unreadable }
        // Some models leave the single probabilities out.
        let likelihood = ((pick["probabilities"] as? [String: Any])?[choice] ?? pick["confidence"]) as? NSNumber
        return Decision(choice: choice, likelihood: likelihood?.doubleValue ?? 0, condition: condition)
    }

    private func decide(_ state: Any, _ questions: [String: Any], timeout: Double, retries: Bool = true) async throws -> [String: Any] {
        guard let endpoint = settings().endpoint(.decision) else { throw AIProblem.notSetUp }
        var request = endpoint.request("systemone", timeout: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": endpoint.model, "state": state, "questions": questions])
        let data: Data, status: Int
        if retries { (data, status) = try await send(request) } else {
            let (answer, response) = try await once(request)
            (data, status) = (answer, response.statusCode)
        }
        try Self.check(status, data)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let answers = object["answers"] as? [String: Any] else { throw AIProblem.unreadable }
        return answers
    }

    // MARK: Setting it up

    /// The names of the service's models that may fit, for the user to pick from.
    public func models(_ use: Use) async throws -> [String] {
        guard let service = settings().service(use) else { throw AIProblem.notSetUp }
        var request = service.request("models", timeout: 30)
        request.httpMethod = "GET"
        if service.base.host == "api.anthropic.com" {
            // Only its chat takes OpenAI's form.
            request.url?.append(queryItems: [URLQueryItem(name: "limit", value: "1000")])
            request.setValue(nil, forHTTPHeaderField: "Authorization")
            request.setValue(service.key, forHTTPHeaderField: "x-api-key")
            request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        }
        if use == .decision, service.base.host == "openrouter.ai" {
            // Left out of the list otherwise.
            request.url?.append(queryItems: [URLQueryItem(name: "output_modalities", value: "decisions")])
        }
        let (data, status) = try await send(request)
        try Self.check(status, data)
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = (object["data"] ?? object["models"]) as? [[String: Any]] else { throw AIProblem.unreadable }
        // Gemini writes "models/" in front. TypeSafe calls the list and the names in it differently.
        return Self.fitting(list.compactMap { (($0["id"] ?? $0["name"]) as? String).map { $0.replacing(/^models\//, with: "") } }, use)
    }

    /// Services list everything they have. All of it when no name tells what it is for.
    static func fitting(_ names: [String], _ use: Use) -> [String] {
        let names = Set(names).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let speech = /(?i)whisper|transcri|\basr\b|speech-to-text/
        let other = /(?i)whisper|transcri|\basr\b|speech|\btts\b|embed|rerank|moderation|image|dall-e|realtime|\baudio\b|video|\bveo\b|sora|ocr/
        let fitting = names.filter {
            switch use {
            case .chat: !$0.contains(other)
            case .speech: $0.contains(speech)
            case .decision: $0.contains(/(?i)\bjev\b/)
            }
        }
        return fitting.isEmpty ? names : fitting
    }

    /// nil when it works, else what is wrong. One word of an answer, or one second of silence: costs next to nothing.
    public func test(_ use: Use) async -> String? {
        do {
            switch use {
            case .chat: _ = try await chat([Message(role: "user", content: "Reply with: OK")], timeout: 60)
            case .speech: _ = try await transcribe([Int16](repeating: 0, count: WaveFile.rate), timeout: 60)
            case .decision:
                // The smallest question there is.
                let answers = try await decide("OK", ["ok": ["type": "noul", "instructions": "The text says OK"]], timeout: 60)
                guard answers["ok"] != nil else { throw AIProblem.unreadable }
            }
            return nil
        } catch {
            return (error as? AIProblem ?? .unreachable).errorDescription
        }
    }

    // MARK: Sending

    /// Tries again twice when the service is busy or broken. Returns every other answer as it is.
    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        var attempt = 0
        while true {
            let (data, response) = try await once(request)
            let status = response.statusCode
            let isBusy = status == 429 ? !Self.isSpent(data) : status >= 500
            guard isBusy, attempt < 2 else { return (data, status) }
            let own = pause * (attempt == 0 ? 1 : 3)
            let asked = response.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init).map { Duration.seconds(min(max($0, 0), 30)) }
            attempt += 1
            try await Task.sleep(for: max(own, asked ?? .zero))
        }
    }

    private func once(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request, delegate: SameOrigin())
            guard let response = response as? HTTPURLResponse else { throw AIProblem.unreadable }
            return (data, response)
        } catch let problem as AIProblem {
            throw problem
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            // The code alone: the description can contain the address.
            Log.warn("ai", "request failed (\((error as NSError).code))")
            throw (error as? URLError)?.code == .timedOut ? AIProblem.slow : .unreachable
        }
    }

    /// OpenAI says 429 for an empty account too.
    private static func isSpent(_ data: Data) -> Bool {
        String(decoding: data.prefix(4000), as: UTF8.self).contains(/insufficient_quota|insufficient_balance|billing/)
    }

    private static func check(_ status: Int, _ data: Data) throws {
        if (200..<300).contains(status) { return }
        let answer = String(decoding: data.prefix(4000), as: UTF8.self)
        switch status {
        case 300..<400: throw AIProblem.moved
        case 401: throw AIProblem.key
        case 403: throw AIProblem.forbidden
        case 402: throw AIProblem.spent
        case 404, 405: throw AIProblem.notFound
        case 413: throw AIProblem.tooLarge
        case 429: throw isSpent(data) ? AIProblem.spent : AIProblem.busy
        case 500...: throw AIProblem.broken
        // Gemini and xAI say 400 for a wrong key, others for a wrong name.
        case 400 where answer.contains(/(?i)(valid|incorrect|invalid) api[ _-]?key|api[ _-]?key (is )?(not valid|invalid|expired)/): throw AIProblem.key
        case 400 where answer.contains(/(?i)model[^"]{0,80}(not exist|not found|not supported)|invalid model|unknown model/): throw AIProblem.notFound
        default: throw AIProblem.refused(status)
        }
    }

    /// The key must not go anywhere else.
    final class SameOrigin: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
            guard let from = task.originalRequest, let old = from.url, let new = request.url, request.httpMethod == from.httpMethod,
                  old.scheme == new.scheme, old.host == new.host, old.port == new.port else { return completionHandler(nil) }
            var next = request
            next.setValue(from.value(forHTTPHeaderField: "Authorization"), forHTTPHeaderField: "Authorization")
            completionHandler(next)
        }
    }

    /// What a model turned down once, so that it isn't sent with every batch.
    private final class Refusals: @unchecked Sendable {
        private let lock = NSLock()
        private var names: [AIEndpoint: Set<String>] = [:]
        func of(_ endpoint: AIEndpoint) -> Set<String> { lock.withLock { names[endpoint] ?? [] } }
        func add(_ new: Set<String>, _ endpoint: AIEndpoint) { lock.withLock { names[endpoint, default: []].formUnion(new) } }
    }
}

/// Written for the user. Never contains the address, the key or what the service answered.
public enum AIProblem: LocalizedError, Equatable {
    case notSetUp, key, forbidden, spent, notFound, busy, broken, refused(Int), moved, unreachable, slow, unreadable, noTimes, tooLarge
    /// Of the Mac's own recognition.
    case language, engine

    public var errorDescription: String? {
        switch self {
        case .notSetUp: "还没有填写 AI 服务，请到「设置 → AI 服务」填写"
        case .key: "密钥不对，请重新复制一次"
        case .forbidden: "密钥没有权限，可能还没开通这个模型，或当前地区不能使用"
        case .spent: "AI 服务的额度用完了"
        case .notFound: "找不到这个模型，请检查地址和模型名"
        case .busy: "AI 服务请求太频繁，请稍后再试"
        case .broken: "AI 服务暂时出错，请稍后再试"
        case .refused(let status): "AI 服务没有接受这段内容（\(status)）"
        case .moved: "这个地址会跳转到别处，请填写跳转后的地址"
        case .unreachable: "连不上 AI 服务，请检查地址和网络"
        case .slow: "AI 服务太久没有回应"
        case .unreadable: "看不懂 AI 服务的回答，请检查地址"
        case .noTimes: "这个识别模型不返回时间，请换成 whisper-1 这类能返回时间的模型"
        case .tooLarge: "这段声音太大，AI 服务收不下"
        case .language: "本机识别不支持这种语言，请到「设置 → AI 服务」换一个识别服务"
        case .engine: "本机识别没有启动，请到「设置 → AI 服务」删除模型后再试"
        }
    }
}
