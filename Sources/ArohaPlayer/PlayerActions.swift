import AppKit
import Foundation
import ArohaCore

/// What actions take and return: the values of JSON.
public enum ActionValue: Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([ActionValue])
    case object([String: ActionValue])

    public var bool: Bool? { if case .bool(let value) = self { value } else { nil } }
    public var number: Double? { if case .number(let value) = self { value } else { nil } }
    public var string: String? { if case .string(let value) = self { value } else { nil } }
    public var array: [ActionValue]? { if case .array(let value) = self { value } else { nil } }
    public var object: [String: ActionValue]? { if case .object(let value) = self { value } else { nil } }
    public subscript(key: String) -> ActionValue? { object?[key] }

    public init(_ value: String?) { self = value.map(ActionValue.string) ?? .null }
    public init(_ value: Int?) { self = value.map { .number(Double($0)) } ?? .null }
    /// JSON has no infinity: a length nobody knows is null.
    public init(_ value: Double?) { self = value.flatMap { $0.isFinite ? .number($0) : nil } ?? .null }
}

extension ActionValue: Codable {
    public init(from decoder: any Decoder) throws {
        let box = try decoder.singleValueContainer()
        if box.decodeNil() {
            self = .null
        } else if let value = try? box.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? box.decode(Double.self) {
            self = .number(value)
        } else if let value = try? box.decode(String.self) {
            self = .string(value)
        } else if let value = try? box.decode([ActionValue].self) {
            self = .array(value)
        } else {
            self = .object(try box.decode([String: ActionValue].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var box = encoder.singleValueContainer()
        switch self {
        case .null: try box.encodeNil()
        case .bool(let value): try box.encode(value)
        case .number(let value):
            if let whole = Int64(exactly: value) { try box.encode(whole) } else if value.isFinite { try box.encode(value) } else { try box.encodeNil() }
        case .string(let value): try box.encode(value)
        case .array(let value): try box.encode(value)
        case .object(let value): try box.encode(value)
        }
    }
}

/// Why an action did not happen. Callers go by `code`, which stays the same between versions; `message` is for people.
public struct ActionError: Error, LocalizedError, Sendable, Equatable {
    public let code: String
    public let message: String
    /// What helps to do better, such as the candidates for a title.
    public let details: [String: ActionValue]
    public init(_ code: String, _ message: String, details: [String: ActionValue] = [:]) {
        self.code = code; self.message = message; self.details = details
    }
    public var errorDescription: String? { message }

    public static func invalid(_ message: String) -> ActionError { ActionError("invalid_argument", message) }
    public static let notPlaying = ActionError("not_playing", "没有正在播放的内容")
}

public struct ActionParameter: Sendable {
    public enum Kind: String, Sendable { case bool, number, integer, string }
    public let name: String
    public let kind: Kind
    public let isRequired: Bool
    public let help: String
    public let range: ClosedRange<Double>?
    public let options: [String]?

    public init(_ name: String, _ kind: Kind, isRequired: Bool = false, help: String, range: ClosedRange<Double>? = nil,
                options: [String]? = nil) {
        self.name = name; self.kind = kind; self.isRequired = isRequired; self.help = help; self.range = range; self.options = options
    }

    func check(_ value: ActionValue) throws {
        switch kind {
        case .bool:
            guard value.bool != nil else { throw ActionError.invalid("参数 \(name) 应为 true 或 false") }
        case .number, .integer:
            guard let number = value.number, number.isFinite else { throw ActionError.invalid("参数 \(name) 应为数字") }
            if kind == .integer, Int(exactly: number) == nil { throw ActionError.invalid("参数 \(name) 应为整数") }
            if let range, !range.contains(number) {
                throw ActionError.invalid("参数 \(name) 应在 \(Self.text(range.lowerBound)) 到 \(Self.text(range.upperBound)) 之间")
            }
        case .string:
            guard let text = value.string, !text.isEmpty else { throw ActionError.invalid("参数 \(name) 应为文字，不能为空") }
            if let options, !options.contains(text) {
                throw ActionError.invalid("参数 \(name) 只能是 \(options.joined(separator: "、"))")
            }
        }
    }

    private static func text(_ number: Double) -> String { Int(exactly: number).map(String.init) ?? String(number) }

    var described: ActionValue {
        var out: [String: ActionValue] = ["name": .string(name), "type": .string(kind.rawValue), "required": .bool(isRequired),
                                          "help": .string(help)]
        if let range { out["min"] = .number(range.lowerBound); out["max"] = .number(range.upperBound) }
        if let options { out["options"] = .array(options.map(ActionValue.string)) }
        return .object(out)
    }
}

/// Something the app can be told to do by name.
public struct PlayerAction {
    public typealias Arguments = [String: ActionValue]

    /// How sure a listener has to be before it does this. For whoever turns speech into actions; a command that was typed
    /// is always meant.
    public enum Certainty: String, Sendable {
        /// Easily undone: do it at once.
        case usual
        /// Takes the viewer away from what is playing: only when there is no doubt.
        case high
    }

    /// What somebody says when they want this, with the arguments it stands for.
    public struct Phrase: Sendable, ExpressibleByStringLiteral {
        public let text: String
        public let arguments: Arguments
        public init(_ text: String, _ arguments: Arguments) { self.text = text; self.arguments = arguments }
        public init(stringLiteral text: String) { self.init(text, [:]) }
    }

    public let name: String
    public let summary: String
    public let parameters: [ActionParameter]
    public let certainty: Certainty
    /// Examples for a listener to choose by, not a complete list. Empty: not something to say.
    public let phrases: [Phrase]
    /// Who registered it; it goes when they go.
    public var owner = ""
    /// What `status` says about it.
    public let state: (@MainActor () -> ActionValue)?
    let run: @MainActor (Arguments) async throws -> ActionValue

    public init(_ name: String, summary: String, parameters: [ActionParameter] = [], certainty: Certainty = .usual,
                phrases: [Phrase] = [], state: (@MainActor () -> ActionValue)? = nil,
                run: @escaping @MainActor (Arguments) async throws -> ActionValue) {
        self.name = name; self.summary = summary; self.parameters = parameters; self.certainty = certainty
        self.phrases = phrases; self.state = state; self.run = run
    }

    var described: ActionValue {
        .object(["name": .string(name), "summary": .string(summary), "parameters": .array(parameters.map(\.described)),
                 "certainty": .string(certainty.rawValue),
                 "phrases": .array(phrases.map { .object(["text": .string($0.text), "arguments": .object($0.arguments)]) })])
    }

    /// Throws what is wrong with them.
    public func check(_ arguments: Arguments) throws {
        for name in arguments.keys.sorted() where !parameters.contains(where: { $0.name == name }) {
            throw ActionError.invalid("没有参数 \(name)")
        }
        for parameter in parameters {
            if let value = arguments[parameter.name], value != .null {
                try parameter.check(value)
            } else if parameter.isRequired {
                throw ActionError.invalid("缺少参数 \(parameter.name)")
            }
        }
    }
}

/// The one entrance for whoever controls the player by name. It only looks things up: nothing runs until it is called.
/// What the player itself does is here from the start; the window and the modules add theirs while they are there.
@MainActor
public final class PlayerActions {
    public static let shared = PlayerActions()
    private var actions: [String: PlayerAction] = [:]
    /// The subtitle that was switched off by name, to come back to while the same film is open.
    private var hiddenSubtitle: (load: Int, id: Int)?
    private var watchers: [UUID: Watcher] = [:]

    init() { for action in Self.basics(self) { actions[action.name] = action } }

    /// A name belongs to whoever has it. False: somebody else does.
    @discardableResult
    public func register(_ action: PlayerAction) -> Bool {
        if let known = actions[action.name], known.owner != action.owner { return false }
        actions[action.name] = action
        watchers.values.forEach { $0.look() }
        return true
    }

    public func remove(owner: String) {
        guard !owner.isEmpty else { return }
        guard actions.values.contains(where: { $0.owner == owner }) else { return }
        actions = actions.filter { $0.value.owner != owner }
        watchers.values.forEach { $0.look() }
    }

    public var list: [PlayerAction] { actions.values.sorted { $0.name < $1.name } }
    public func has(_ name: String) -> Bool { actions[name] != nil }

    /// Throws what `perform` would say about these arguments.
    public func check(_ name: String, _ arguments: PlayerAction.Arguments) throws { try find(name).check(arguments) }

    public func perform(_ name: String, _ arguments: PlayerAction.Arguments = [:]) async throws -> ActionValue {
        let action = try find(name)
        try action.check(arguments)
        return try await action.run(arguments)
    }

    private func find(_ name: String) throws -> PlayerAction {
        guard let action = actions[name] else {
            throw ActionError("unavailable", "动作 \(name) 不可用：没有这个动作，或者它所属的模块没有开启")
        }
        return action
    }

    /// What `status` says, now and after every change, for whoever would otherwise keep asking. Playing on is no change, a
    /// jump is. Somebody slow gets the newest state, not all of them. Costs nothing while nobody listens.
    public func changes() -> AsyncStream<ActionValue> {
        let (stream, out) = AsyncStream.makeStream(of: ActionValue.self, bufferingPolicy: .bufferingNewest(1))
        let id = UUID(), watcher = Watcher(self, out)
        watchers[id] = watcher
        let jumps = PlayerModel.shared.addObserver { if case .seeked = $0 { watcher.tell() } }
        out.onTermination = { [weak self] _ in
            Task { @MainActor in
                self?.watchers[id] = nil
                PlayerModel.shared.removeObserver(jumps)
            }
        }
        watcher.look()
        return stream
    }

    var watcherCount: Int { watchers.count }

    @MainActor
    private final class Watcher {
        private unowned let table: PlayerActions
        private let out: AsyncStream<ActionValue>.Continuation
        private var last: ActionValue?
        /// Of the newest look. Older ones still report once, which no longer matters.
        private var number = 0

        init(_ table: PlayerActions, _ out: AsyncStream<ActionValue>.Continuation) { self.table = table; self.out = out }

        func look() {
            number += 1
            let number = number
            // Without the position, which would report every moment of the film.
            let state = withObservationTracking { table.status(position: false) } onChange: { [weak self] in
                // It is told before the value changes, and several often change together.
                Task { @MainActor in if let self, self.number == number { self.look() } }
            }
            guard state != last else { return }
            last = state
            tell()
        }

        func tell() { out.yield(table.status()) }
    }
}

// MARK: - The player's own

private extension PlayerActions {
    static func basics(_ table: PlayerActions) -> [PlayerAction] {
        [
            PlayerAction("play", summary: "继续播放", phrases: ["继续", "继续播放", "接着放", "播放"]) { _ in try steer { $0.play() } },
            PlayerAction("pause", summary: "暂停", phrases: ["暂停", "停一下", "先停", "停下来", "暂停播放"]) { _ in try steer { $0.pause() } },
            PlayerAction("toggle", summary: "在播放和暂停之间切换") { _ in try steer { $0.togglePause() } },
            PlayerAction("seek", summary: "跳到某处", parameters: [
                ActionParameter("position", .number, isRequired: true, help: "位置，单位秒", range: 0...1e7),
            ], phrases: [
                Phrase("从头开始", ["position": .number(0)]), Phrase("跳到十分钟", ["position": .number(600)]),
                Phrase("回到十分钟", ["position": .number(600)]),
            ]) { arguments in
                let position = arguments["position"]?.number ?? 0
                return try steer(started: true) { model in
                    if model.duration > 0, position > model.duration {
                        throw ActionError.invalid("位置超出片长，片长为 \(Int(model.duration)) 秒")
                    }
                    model.seek(to: position)
                }
            },
            PlayerAction("skip", summary: "向前或向后跳", parameters: [
                ActionParameter("seconds", .number, isRequired: true, help: "秒数，负数向后跳", range: -1e7...1e7),
            ], phrases: [
                Phrase("快进", ["seconds": .number(10)]), Phrase("往前跳三十秒", ["seconds": .number(30)]),
                Phrase("后退", ["seconds": .number(-10)]), Phrase("倒回去五秒", ["seconds": .number(-5)]),
                Phrase("快进三十秒", ["seconds": .number(30)]), Phrase("前进十秒", ["seconds": .number(10)]),
                Phrase("快退", ["seconds": .number(-10)]), Phrase("快退十秒", ["seconds": .number(-10)]),
                Phrase("后退十秒", ["seconds": .number(-10)]), Phrase("往回跳十秒", ["seconds": .number(-10)]),
            ]) { arguments in
                try steer(started: true) { $0.seek(by: arguments["seconds"]?.number ?? 0) }
            },
            PlayerAction("speed", summary: "设置倍速", parameters: [
                ActionParameter("value", .number, isRequired: true, help: "倍速，1 为原速", range: 0.25...4),
            ], phrases: [
                Phrase("一点五倍速", ["value": .number(1.5)]), Phrase("恢复原速", ["value": .number(1)]), Phrase("正常速度", ["value": .number(1)]),
            ]) { arguments in
                try steer(started: true) { $0.setSpeed(arguments["value"]?.number ?? 1) }
            },
            PlayerAction("next", summary: "播放下一集", certainty: .high, phrases: ["下一集", "放下一集"]) { _ in
                try await move(1, PlaybackLauncher.shared.hasNext, "no_next", "没有下一集")
            },
            PlayerAction("previous", summary: "播放上一集", certainty: .high, phrases: ["上一集", "回到上一集"]) { _ in
                try await move(-1, PlaybackLauncher.shared.hasPrevious, "no_previous", "没有上一集")
            },
            PlayerAction("close", summary: "关闭当前播放的内容", certainty: .high, phrases: ["关闭播放", "关掉不看了"]) { _ in
                try open().stop()
                return .object([:])
            },
            PlayerAction("volume", summary: "设置或增减音量，value 和 by 填一个", parameters: [
                ActionParameter("value", .number, help: "音量，100 为原始音量", range: 0...150),
                ActionParameter("by", .number, help: "增减多少，负数调小", range: -150...150),
            ], phrases: [
                Phrase("大声点", ["by": .number(10)]), Phrase("小声点", ["by": .number(-10)]), Phrase("音量调到五十", ["value": .number(50)]),
                Phrase("大点声", ["by": .number(10)]), Phrase("小点声", ["by": .number(-10)]), Phrase("音量五十", ["value": .number(50)]),
                Phrase("声音大一点", ["by": .number(10)]), Phrase("声音小一点", ["by": .number(-10)]),
            ], state: { ActionValue(PlayerModel.shared.volume) }) { arguments in
                let value = arguments["value"]?.number, by = arguments["by"]?.number
                guard (value == nil) != (by == nil) else { throw ActionError.invalid("value 和 by 要填一个，只能填一个") }
                let model = try open(started: true)
                let wanted = value ?? model.volume + (by ?? 0)
                // As with the slider: whoever turns it up wants to hear something.
                if model.isMuted, wanted > 0, (by ?? 1) > 0 { model.toggleMute() }
                model.setVolume(wanted)
                return .object(["volume": ActionValue(model.volume), "muted": .bool(model.isMuted)])
            },
            PlayerAction("mute", summary: "打开或关闭静音", parameters: [
                ActionParameter("on", .bool, isRequired: true, help: "true 静音，false 恢复声音"),
            ], phrases: [Phrase("静音", ["on": .bool(true)]), Phrase("取消静音", ["on": .bool(false)]), Phrase("恢复声音", ["on": .bool(false)])],
            state: { .bool(PlayerModel.shared.isMuted) }) { arguments in
                let model = try open(started: true)
                if arguments["on"]?.bool != model.isMuted { model.toggleMute() }
                return .object(["on": .bool(model.isMuted)])
            },
            PlayerAction("subtitles", summary: "显示或关闭字幕", parameters: [
                ActionParameter("on", .bool, isRequired: true, help: "true 显示，false 关闭"),
            ], phrases: [
                Phrase("打开字幕", ["on": .bool(true)]), Phrase("关掉字幕", ["on": .bool(false)]), Phrase("显示字幕", ["on": .bool(true)]),
                Phrase("关闭字幕", ["on": .bool(false)]), Phrase("把字幕打开", ["on": .bool(true)]), Phrase("把字幕关掉", ["on": .bool(false)]),
            ],
            state: { .bool(PlayerModel.shared.selectedSubtitle != nil) }) { [unowned table] arguments in
                try table.showSubtitles(arguments["on"]?.bool == true)
            },
            PlayerAction("track", summary: "换一条字幕或音轨，编号见 status 的 states.track", parameters: [
                ActionParameter("kind", .string, isRequired: true, help: "subtitle 字幕，audio 音轨", options: ["subtitle", "audio"]),
                ActionParameter("id", .integer, isRequired: true, help: "轨道编号", range: 0...100_000),
            ], state: { tracks(PlayerModel.shared) }) { arguments in
                let model = try open(started: true)
                let kind: Track.Kind = arguments["kind"]?.string == "audio" ? .audio : .subtitle
                let id = Int(arguments["id"]?.number ?? 0)
                guard model.tracks.contains(where: { $0.kind == kind && $0.id == id }) else {
                    throw ActionError("no_track", "没有这条\(kind == .audio ? "音轨" : "字幕")", details: ["tracks": tracks(model)])
                }
                model.selectTrack(kind, id: id)
                return .object(["tracks": tracks(model)])
            },
            PlayerAction("screenshot", summary: "截取当前画面，存到截图文件夹", parameters: [
                ActionParameter("subtitles", .bool, help: "是否包含字幕，不填时按应用的设置"),
                ActionParameter("ago", .number, help: "截取多少秒之前的画面，语音口令开启时有效", range: 0...FrameHistory.length),
            ], phrases: ["截图", "截一下", "截个图", "截屏", "截张图"]) { arguments in
                let model = try open(started: true), ago = arguments["ago"]?.number ?? 0
                let file = if let subtitles = arguments["subtitles"]?.bool {
                    await model.screenshot(includeSubtitles: subtitles, ago: ago)
                } else {
                    await model.screenshot(ago: ago)
                }
                guard let file else {
                    // macOS shows no frame then, so there is none to take.
                    let isHidden = !model.isAudioOnly && model.surface?.window?.occlusionState.contains(.visible) == false
                    throw ActionError("screenshot_failed", isHidden ? "播放窗口被完全遮住、已最小化或不在当前桌面，无法截图" : "截图失败")
                }
                return .object(["file": .string(file.path)])
            },
            PlayerAction("status", summary: "查询当前状态") { [unowned table] _ in table.status() },
            PlayerAction("list", summary: "列出现在能用的动作") { [unowned table] _ in
                .object(["actions": .array(table.list.map(\.described))])
            },
        ]
    }

    typealias Phrase = PlayerAction.Phrase

    /// Both kinds a viewer can choose from. Titles as in the menu.
    static func tracks(_ model: PlayerModel) -> ActionValue {
        .array(model.tracks.filter { $0.kind != .video }.map { track in
            .object(["kind": .string(track.kind.rawValue), "id": ActionValue(track.id), "title": .string(track.displayTitle),
                     "selected": .bool(track.isSelected)])
        })
    }

    func showSubtitles(_ on: Bool) throws -> ActionValue {
        let model = try Self.open(started: true), load = model.session.loadToken
        if on, model.selectedSubtitle == nil {
            let choices = model.tracks.filter { $0.kind == .subtitle && $0.id != model.secondarySubtitleId }
            let last = hiddenSubtitle.flatMap { hidden in hidden.load == load ? choices.first { $0.id == hidden.id } : nil }
            guard let track = last ?? choices.first(where: \.isDefault) ?? choices.first else {
                throw ActionError("no_track", "这部影片没有可以显示的字幕")
            }
            model.selectTrack(.subtitle, id: track.id)
        } else if !on, let shown = model.selectedSubtitle {
            hiddenSubtitle = (load, shown.id)
            model.selectTrack(.subtitle, id: nil)
        }
        return .object(["on": .bool(model.selectedSubtitle != nil)])
    }

    static func open(started: Bool = false) throws -> PlayerModel {
        let model = PlayerModel.shared
        guard model.isActive else { throw ActionError.notPlaying }
        if started {
            if model.isFailed { throw ActionError("playback_failed", "当前内容无法播放") }
            guard model.session.started else { throw ActionError("not_ready", "影片还在载入") }
        }
        return model
    }

    /// In a room the command goes to the room, which decides and then moves this player: that is no result yet. While the
    /// room's time is unknown, commands reach only this player.
    static func steer(started: Bool = false, _ act: (PlayerModel) throws -> Void) throws -> ActionValue {
        let model = try open(started: started)
        if model.isFailed { throw ActionError("playback_failed", "当前内容无法播放") }
        let toRoom = model.steering?.position != nil
        try act(model)
        return .object(["sentToRoom": .bool(toRoom)])
    }

    static func move(_ offset: Int, _ isThere: Bool, _ code: String, _ message: String) async throws -> ActionValue {
        _ = try open()
        guard isThere else { throw ActionError(code, message) }
        let opening: PlaybackLauncher.Opening
        do { opening = try await PlaybackLauncher.shared.step(offset) } catch let error as ActionError { throw error } catch {
            throw ActionError.opening(error, server: nil)
        }
        if opening == .superseded { throw ActionError.interrupted }
        return .object(["sentToRoom": .bool(opening == .room)])
    }

    func status(position: Bool = true) -> ActionValue {
        let model = PlayerModel.shared
        var out: [String: ActionValue] = ["playing": .bool(model.isActive), "inRoom": .bool(model.room != nil)]
        var states: [String: ActionValue] = [:]
        for action in actions.values { if let state = action.state { states[action.name] = state() } }
        out["states"] = .object(states)
        guard let request = model.request else { return .object(out) }
        let item = request.item, isEpisode = item?.kind == .episode
        out["phase"] = .string(model.phase.name)
        out["title"] = .string(request.title)
        out["id"] = ActionValue(item?.id)
        out["season"] = ActionValue(isEpisode ? item?.parentIndex : nil)
        out["episode"] = ActionValue(isEpisode ? item?.index : nil)
        out["episodeTitle"] = ActionValue(isEpisode ? item?.title : nil)
        if position { out["position"] = ActionValue(model.position) }
        out["duration"] = model.duration > 0 ? ActionValue(model.duration) : .null
        out["paused"] = .bool(model.isPaused)
        out["speed"] = ActionValue(model.speed)
        out["hasNext"] = .bool(PlaybackLauncher.shared.hasNext)
        out["hasPrevious"] = .bool(PlaybackLauncher.shared.hasPrevious)
        return .object(out)
    }
}

private extension PlayerPhase {
    /// Without the reason of a failure, which can name an address.
    var name: String {
        switch self {
        case .idle: "idle"
        case .loading: "loading"
        case .playing: "playing"
        case .paused: "paused"
        case .buffering: "buffering"
        case .ended: "ended"
        case .failed: "failed"
        }
    }
}

public extension ActionError {
    /// For what a server or library says when it is asked for something to play. `server`: a name without an address.
    static func opening(_ error: any Error, server: String?) -> ActionError {
        let name = server.map { "「\($0)」" } ?? "服务器"
        switch CatalogTrouble(error) {
        case .gone: return ActionError("not_found", "这部内容已经不在\(name)里")
        case .unreachable:
            return ActionError("server_unreachable", "连不上\(name)", details: server.map { ["servers": .array([.string($0)])] } ?? [:])
        case .other: return ActionError("playback_failed", "\(name)没有给出可以播放的地址")
        }
    }

    internal static let interrupted = ActionError("interrupted", "播放已被取消，或者改为播放其他内容")
}

public extension PlaybackLauncher {
    /// Plays an item for somebody who wants to know whether it worked: returns once it runs. True as soon as a room has been
    /// told, because the room decides what follows. After `deadline` it does not begin to play any more; what the viewer
    /// picked meanwhile is left alone.
    func playAndWait(_ item: MediaItem, at position: Double?, until deadline: ContinuousClock.Instant) async throws -> Bool {
        let model = PlayerModel.shared, late = ActionError("timeout", "影片在限定时间内没有开始播放")
        var isLate = false
        let opening = Task { try await open(item, at: position, if: { !isLate }) }
        let limit = Task {
            try await Task.sleep(until: deadline)
            isLate = true
            opening.cancel()
        }
        defer { limit.cancel() }
        let result: Opening
        do {
            result = try await withTaskCancellationHandler { try await opening.value } onCancel: { opening.cancel() }
        } catch { throw isLate ? late : error }
        switch result {
        case .superseded: throw isLate ? late : ActionError.interrupted
        case .room: return true
        case .here(let load):
            while true {
                // First: giving up on a film that hangs ends its load as well.
                if model.isFailed, model.request?.item?.ref == item.ref {
                    throw ActionError("playback_failed", "无法播放，原因见 Aroha 里的提示")
                }
                // Closed, or something else was picked meanwhile.
                guard model.isActive, model.session.loadToken == load else { throw ActionError.interrupted }
                if model.session.started { return false }
                if isLate {
                    // Whatever is still being resolved by now is somebody else's.
                    model._stop(keepingPendingStart: true)
                    throw late
                }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
    }
}
