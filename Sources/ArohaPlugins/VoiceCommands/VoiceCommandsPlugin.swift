import Foundation
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK
import ArohaVoice

/// 语音口令: listens while something is open, and does what the phrases of `PlayerActions` stand for.
@MainActor
final class VoiceCommandsPlugin: BuiltinPlugin {
    static let id = "aroha.voice-commands"
    static let manifest = PluginManifest(
        id: id, name: "语音口令",
        summary: "播放时直接说「截图」「暂停」「快进三十秒」。在这台 Mac 上识别，声音不上传，也不录下来",
        symbol: "waveform", tint: "#FF7A59", enabledByDefault: false, category: "工具")

    static var settings: PluginSettings { PluginSettings(pluginId: id) }

    init() {}

    func activate(_ context: PluginContext) async {
        // Outside the app the system would end the process when it asks for the microphone.
        guard TogetherVoice.mayRecord else { return }
        context.observeProperty("sub-text") { VoiceCommands.shared.filmSays($0) }
        VoiceCommands.shared.begin()
    }

    func deactivate() { VoiceCommands.shared.end() }
}

/// Listening and what came of it. Runs only between `begin` and `end`.
@MainActor @Observable
final class VoiceCommands {
    static let shared = VoiceCommands()

    enum State: Equatable { case off, waiting, preparing, listening, inRoom, denied, failed(String) }
    struct Heard: Identifiable, Equatable {
        let id: Int
        var text: String
        var result: String
        var isDone: Bool
    }

    private(set) var state = State.off
    /// The latest first, for the settings page. Kept nowhere else.
    private(set) var heard: [Heard] = []

    /// Whoever sees something worth a picture takes a moment to say so.
    private static let reaction = 0.8

    @ObservationIgnored private var isOn = false
    @ObservationIgnored private var speech: CommandSpeech?
    @ObservationIgnored private var microphone: CommandMicrophone?
    @ObservationIgnored private var preparing: Task<Void, Never>?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var line: String?
    @ObservationIgnored private var pastLines: [(text: String, end: ContinuousClock.Instant)] = []
    @ObservationIgnored private var count = 0
    /// Of the newest look at what plays; an older one still reports once.
    @ObservationIgnored private var look = 0

    // MARK: On and off

    func begin() {
        guard !isOn else { return }
        isOn = true
        follow()
    }

    func end() {
        isOn = false
        rest(.off)
        speech = nil
        heard = []
        line = nil
        pastLines = []
    }

    /// After the user allowed the microphone, or to try again.
    func retry() {
        guard isOn else { return }
        rest(.waiting)
        update()
    }

    private func follow() {
        guard isOn else { return }
        look += 1
        let look = look
        withObservationTracking { _ = Self.wish } onChange: { [weak self] in
            Task { @MainActor in if let self, self.look == look { self.follow() } }
        }
        update()
    }

    private enum Wish { case listen, wait, room }
    /// In a room the microphone is for the friends.
    private static var wish: Wish {
        guard PlayerModel.shared.isActive else { return .wait }
        return TogetherRoom.shared.voice == nil ? .listen : .room
    }

    private func update() {
        switch Self.wish {
        case .wait: rest(.waiting)
        case .room: rest(.inRoom)
        case .listen: if microphone == nil, preparing == nil { listen() }
        }
    }

    private func rest(_ state: State) {
        preparing?.cancel()
        preparing = nil
        work?.cancel()
        work = nil
        microphone?.stop()
        microphone = nil
        PlayerModel.shared.keepsRecentPictures = false
        self.state = state
    }

    private func listen() {
        state = .preparing
        let speech = speech ?? CommandSpeech()
        self.speech = speech
        preparing = Task {
            do {
                try await speech.prepare()
                guard !Task.isCancelled else { return }
                open(speech)
            } catch {
                guard !Task.isCancelled else { return }
                state = .failed(error.localizedDescription)
            }
        }
    }

    private func open(_ speech: CommandSpeech) {
        // The main queue keeps the order, which a task for each would not.
        let microphone = CommandMicrophone { [weak self] state in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.changed(state) } }
        } onUtterance: { [weak self] utterance, overSpeakers in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.take(utterance, overSpeakers, speech) } }
        }
        self.microphone = microphone
        PlayerModel.shared.keepsRecentPictures = true
        microphone.start(headphones: Dictionary(TogetherVoice.outputs.map { ($0.id, $0.isHeadphones) }) { $1 })
    }

    private func changed(_ state: CommandMicrophone.State) {
        guard microphone != nil else { return }
        switch state {
        case .off: break
        case .on: self.state = .listening
        case .denied: self.state = .denied
        case .failed: self.state = .failed("麦克风打不开")
        }
    }

    // MARK: Hearing

    func filmSays(_ text: String?) {
        let now = ContinuousClock.now
        pastLines.removeAll { $0.end + .seconds(4) < now }
        if let line { pastLines.append((line, now)) }
        line = text.flatMap { $0.isEmpty ? nil : $0 }
    }

    private func take(_ utterance: Utterance, _ overSpeakers: Bool, _ speech: CommandSpeech) {
        guard microphone != nil else { return }
        let now = ContinuousClock.now, said = now - .seconds(utterance.age)
        // As it was said, before a slow answer to an earlier one.
        let lines = overSpeakers ? pastLines.filter { $0.end + .seconds(4) >= now }.map(\.text) + [line].compactMap { $0 } : []
        let earlier = work
        work = Task {
            await earlier?.value
            guard !Task.isCancelled else { return }
            let matcher = CommandMatcher(PlayerActions.shared.list)
            do {
                let text = try await speech.recognise(utterance.samples, speechEnd: utterance.speechEnd, hints: matcher.hints)
                guard !Task.isCancelled, !CommandMatcher.plain(text).isEmpty else { return }
                await answer(text, matcher, lines, said: said)
            } catch {
                Log.warn("voice", "not recognised: \(error.localizedDescription)")
            }
        }
    }

    /// What is heard goes into no log. `said`: when the voice began.
    func answer(_ text: String, _ matcher: CommandMatcher, _ lines: [String], said: ContinuousClock.Instant) async {
        if CommandMatcher.isInFilm(text, lines) { return note(text, "片中台词，已忽略") }
        var command = matcher.match(text)
        if command == nil, let service = Self.jev(for: text) {
            do { command = try await JevChooser(service: service).choose(text, matcher.templates) } catch {
                guard !Task.isCancelled else { return }
                return note(text, "Jev 没有回答：\(error.localizedDescription)")
            }
        }
        guard !Task.isCancelled else { return }
        guard var command else { return note(text, "不是口令") }
        if command.action == "screenshot" {
            command.arguments["ago"] = .number(min(3, said.duration(to: .now) / .seconds(1) + Self.reaction))
        }
        do {
            let result = try await PlayerActions.shared.perform(command.action, command.arguments)
            note(text, "已执行「\(command.phrase)」", isDone: true)
            if let hint = Self.hint(command, result) { PlayerModel.shared.osdMessage = hint }
        } catch {
            note(text, error.localizedDescription)
            PlayerModel.shared.osdMessage = error.localizedDescription
        }
    }

    /// What the player says when the same is done with a key or in the menu. Nil: it shows by itself, as a pause does, or
    /// says so already, as a screenshot does.
    static func hint(_ command: SpokenCommand, _ result: ActionValue) -> String? {
        func number(_ name: String) -> Double { command.arguments[name]?.number ?? 0 }
        func onOff(_ name: String) -> String { "\(name)：\(result["on"]?.bool == true ? "打开" : "关闭")" }
        switch command.action {
        case "volume": return result["volume"]?.number.map { "音量 \(Int($0.rounded()))%" }
        case "mute": return result["on"]?.bool == true ? "静音" : "取消静音"
        case "skip":
            let seconds = number("seconds")
            return seconds > 0 ? "快进 \(Int(seconds)) 秒" : "快退 \(Int(-seconds)) 秒"
        case "seek":
            let place = Int(number("position"))
            return place >= 3600 ? String(format: "跳到 %d:%02d:%02d", place / 3600, place / 60 % 60, place % 60)
                : String(format: "跳到 %d:%02d", place / 60, place % 60)
        case "speed": return "速度 " + String(format: "%g×", (number("value") * 100).rounded() / 100)
        case "subtitles": return "字幕：\(PlayerModel.shared.selectedSubtitle?.displayTitle ?? "关闭")"
        case "danmaku": return onOff("弹幕")
        case "upscaling": return onOff("超分")
        case "interpolation": return onOff("补帧")
        default: return nil
        }
    }

    private func note(_ text: String, _ result: String, isDone: Bool = false) {
        count += 1
        heard.insert(Heard(id: count, text: text, result: result, isDone: isDone), at: 0)
        if heard.count > 8 { heard.removeLast() }
    }

    // MARK: Jev

    static var usesJev: Bool {
        get { VoiceCommandsPlugin.settings.bool("jev") }
        set { VoiceCommandsPlugin.settings.set("jev", newValue) }
    }
    /// Only for this; without it the one of the AI services is used, when that is OpenRouter.
    static var ownKey: String? {
        get { VoiceCommandsPlugin.settings.secret("openrouter") }
        set { VoiceCommandsPlugin.settings.setSecret("openrouter", newValue) }
    }
    static var sharedKey: String? {
        let services = AISettings.load()
        return [(services.address, services.key), (services.speechAddress, services.speechKey)]
            .first { $0.0.contains("openrouter.ai") && $0.1?.isEmpty == false }?.1
    }
    /// Longer talk is hardly a command, and none of its business.
    private static func jev(for text: String) -> DecisionService? {
        guard usesJev, (2...15).contains(CommandMatcher.plain(text).count), let key = ownKey ?? sharedKey, !key.isEmpty else { return nil }
        return DecisionService(key: key)
    }
}
