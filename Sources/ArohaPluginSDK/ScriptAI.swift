import Foundation
@preconcurrency import JavaScriptCore
import Observation
import ArohaCore
import ArohaPlayer

/// `aroha.ai`: the AI service from the settings, for official modules with `ai` in their manifest. It costs the user money.
///
/// The script never learns the address, the key or the model, and never gets the sound of the film, only what was said.
@MainActor
final class ScriptAI {
    /// What a manifest's `ai` may name.
    nonisolated static let uses = ["chat", "transcribe"]
    private static let cancelled = ScriptLibrary.Failure("已取消")

    private let service: AIService
    private let uses: Set<String>
    private var running: [UUID: Task<String, any Error>] = [:]
    private var audio: FilmAudio?
    /// The languages heard in it so far.
    private var spoken: [String: Double] = [:]
    /// The film the requests belong to.
    private var filmId = ScriptAI.current
    private var isClosed = false

    init(_ service: AIService, uses: [String]) {
        self.service = service
        self.uses = Set(uses)
        watchFilm()
    }

    /// `translate`: macOS does it, in place of `chat`. `local`: the languages the device can recognise without a download,
    /// false when a service does it. `download`: 0...1, only while a speech model is being downloaded.
    var status: [String: Any] {
        var status: [String: Any] = ["chat": uses.contains("chat") && service.isReady(.chat),
                                     "translate": uses.contains("chat") && service.translatesLocally,
                                     "transcribe": uses.contains("transcribe") && service.isReady(.speech)]
        if uses.contains("transcribe") {
            status["local"] = service.localLanguages.map { $0 as Any } ?? false
            if let download = service.speechDownload { status["download"] = download }
        }
        return status
    }

    /// Ends everything that runs. Used up tokens are not given back, but no new ones go.
    func cancel() {
        running.values.forEach { $0.cancel() }
        running = [:]
        audio?.close()
        audio = nil
    }

    func close() {
        isClosed = true
        cancel()
    }

    /// `work` until it ends or is cancelled.
    func run(_ use: String, _ work: @escaping @MainActor (ScriptAI) async throws -> String) async throws -> String {
        guard uses.contains(use) else { throw ScriptLibrary.Failure("manifest.json 的 ai 里没有 \"\(use)\"") }
        filmChanged()
        let id = UUID()
        let task = Task { @MainActor in try await work(self) }
        running[id] = task
        defer { running[id] = nil }
        do {
            return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
        } catch {
            if error is CancellationError || task.isCancelled { throw Self.cancelled }
            throw error
        }
    }

    // MARK: Chat

    func chat(_ options: [String: Any]) async throws -> String {
        let wrong = ScriptLibrary.Failure("ai.chat 要 messages：[{ role, content }]")
        guard let list = options["messages"] as? [[String: Any]], (1...100).contains(list.count) else { throw wrong }
        let messages = try list.map { entry -> AIService.Message in
            guard let role = entry["role"] as? String, ["system", "user", "assistant"].contains(role),
                  let content = entry["content"] as? String else { throw wrong }
            return AIService.Message(role: role, content: content)
        }
        let reply = try await service.chat(messages, json: options["json"] as? Bool ?? false,
                                           temperature: Self.number(options["temperature"]).map { min(max($0, 0), 2) },
                                           timeout: min(max(Self.number(options["timeout"]) ?? 120, 5), 600))
        return try Self.json(["text": reply.text, "finish": reply.finish])
    }

    /// With the translation of macOS. `sample`: more of the same text, to tell its language by.
    func translate(_ options: [String: Any]) async throws -> String {
        guard let texts = options["texts"] as? [String], (1...500).contains(texts.count), let to = options["to"] as? String,
              to.wholeMatch(of: /[a-z]{2,3}(-[A-Za-z]{2,4})?/) != nil else {
            throw ScriptLibrary.Failure("ai.translate 要 texts：[文字]，和 to：语言代码")
        }
        guard service.translatesLocally else { throw ScriptLibrary.Failure("用户没有选系统翻译") }
        guard let from = SystemTranslation.language(of: options["sample"] as? String ?? texts.joined(separator: "\n")) else {
            throw ScriptLibrary.Failure("认不出原文是什么语言")
        }
        // Nothing to do, and macOS would call it an error.
        let found = from == to ? texts : try await SystemTranslation.shared.translate(texts, from: from, to: to)
        return try Self.json(["texts": found, "from": from])
    }

    // MARK: Speech

    func transcribe(_ options: [String: Any]) async throws -> String {
        guard let from = Self.number(options["from"]), from >= 0, from < 1e6 else { throw ScriptLibrary.Failure("ai.transcribe 要 from，从第几秒开始") }
        // Ten minutes are 19 MB; the services take 25.
        let length = min(max(Self.number(options["length"]) ?? 300, 10), 600)
        guard service.isReady(.speech) else { throw AIProblem.notSetUp }
        let audio = try await film()
        let watch = PlayerModel.shared.giveWay { audio.isHeld = $0 }
        defer { watch?.cancel() }
        let sound = try await audio.read(from: from, length: length)
        watch?.cancel()
        try Task.checkCancellation()

        let isSilent = sound.samples.isEmpty || sound.isSilent
        var segments: [AIService.Segment] = []
        if !isSilent {
            let language = (options["language"] as? String).flatMap { $0.wholeMatch(of: /[a-z]{2,3}/) == nil ? nil : $0 }
            let found = try await service.transcribe(sound.samples, language: language,
                                                     prompt: (options["prompt"] as? String).map { String($0.suffix(600)) }, spoken: spoken)
            if self.audio === audio { spoken = found.spoken }
            segments = found.segments
        }
        let total = sound.to - sound.from
        return try Self.json([
            "from": sound.from, "to": sound.to, "done": sound.isLast, "silent": isSilent, "track": audio.track,
            // Models fill the last window up to its end, past the sound.
            "segments": segments.filter { $0.start < total }.map { segment in
                let start = sound.from + segment.start, end = sound.from + min(segment.end, total)
                return ["start": start, "end": end, "text": segment.text, "noSpeech": segment.noSpeech as Any? ?? NSNull(),
                        "quiet": sound.isQuiet(start, end)] as [String: Any]
            },
        ])
    }

    /// The reader of the film that plays, kept from one stretch to the next as long as the viewer stays with the track.
    private func film() async throws -> FilmAudio {
        let player = PlayerModel.shared
        guard let request = player.request, player.duration > 0, !player.tracks.isEmpty else { throw ScriptLibrary.Failure("没有正在播放的影片") }
        let start = await player.property("demuxer-start-time").flatMap(Double.init)
        try Task.checkCancellation()
        let wanted = try FilmAudio(request, tracks: player.tracks, startTime: start)
        if let audio, audio.isSame(as: wanted) { return audio }
        audio?.close()
        audio = wanted
        spoken = [:]
        return wanted
    }

    // MARK: The film

    /// Not the address: a module may put a file from this Mac in its place while it loads.
    private static var current: String? {
        PlayerModel.shared.request.map { $0.item?.ref.description ?? $0.url.absoluteString }
    }

    private func filmChanged() {
        guard filmId != Self.current else { return }
        filmId = Self.current
        cancel()
    }

    private func watchFilm() {
        withObservationTracking { _ = Self.current } onChange: { [weak self] in
            // This runs just before the change.
            Task { @MainActor in
                guard let self, !self.isClosed else { return }
                self.filmChanged()
                self.watchFilm()
            }
        }
    }

    // MARK: Values

    private static func number(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
        return number.doubleValue
    }

    static func json(_ object: [String: Any]) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self)
    }
}

extension ScriptPlugin {
    /// Why this module can't use it.
    var noAI: String {
        manifest.ai == nil ? "manifest.json 里没有 \"ai\"，用不了 aroha.ai" : "只有从「发现」里安装的官方模块能用 aroha.ai"
    }
    private static let maxQuestion = 1 << 20

    func installAI(_ def: (String, Any) -> Void) {
        let status: @convention(block) () -> String? = { [weak self] in
            MainActor.assumeIsolated {
                guard let status = self?.ai?.status else { return nil }
                return try? ScriptAI.json(status)
            }
        }
        def("aiStatus", status)

        let ask: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] use, options, resolve, reject in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let ai = self.ai else {
                    self.call(reject, [self.noAI])
                    return
                }
                let use = Self.text(use) ?? "", text = Self.text(options) ?? ""
                self.answer(resolve, reject) { _ in
                    guard text.utf8.count <= Self.maxQuestion, let options = Self.json(text) as? [String: Any] else {
                        throw ScriptLibrary.Failure("内容写法不对，或者超过 1 MB")
                    }
                    return try await ai.run(use == "translate" ? "chat" : use) {
                        switch use {
                        case "chat": try await $0.chat(options)
                        case "translate": try await $0.translate(options)
                        default: try await $0.transcribe(options)
                        }
                    }
                }
            }
        }
        def("aiAsk", ask)

        let cancel: @convention(block) () -> Void = { [weak self] in MainActor.assumeIsolated { self?.ai?.cancel() } }
        def("aiCancel", cancel)
    }
}
