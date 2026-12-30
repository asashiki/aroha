import Foundation
@preconcurrency import JavaScriptCore
import ArohaPlayer

/// What a script writes to `aroha.actions.add`.
private struct ActionSpec: Decodable {
    struct Parameter: Decodable {
        var name: String
        var type: String
        var required: Bool?
        var help: String?
        var min: Double?
        var max: Double?
        var options: [String]?
    }

    /// A text alone, or with the arguments it stands for.
    struct Phrase: Decodable {
        var text: String
        var arguments: PlayerAction.Arguments
        private enum Key: CodingKey { case text, arguments }

        init(from decoder: any Decoder) throws {
            if let text = try? decoder.singleValueContainer().decode(String.self) {
                (self.text, arguments) = (text, [:])
            } else {
                let box = try decoder.container(keyedBy: Key.self)
                text = try box.decode(String.self, forKey: .text)
                arguments = try box.decodeIfPresent(PlayerAction.Arguments.self, forKey: .arguments) ?? [:]
            }
        }
    }

    var name: String
    var summary: String
    var certainty: String?
    var parameters: [Parameter]?
    var phrases: [Phrase]?
}

struct ActionReply: Sendable {
    var json: String?
    var problem: String?
}

/// `aroha.actions`: a script's own entries in `PlayerActions`, for the terminal, agents and the voice, and the use of
/// the player's.
extension ScriptPlugin {
    static let maxActions = 16

    /// What a script may call. Not what tells about the user's library or history: `access` is for that.
    private static let callable: Set<String> = [
        "play", "pause", "toggle", "seek", "skip", "speed", "volume", "mute", "subtitles", "track", "screenshot",
        "next", "previous", "close", "window", "danmaku", "upscaling", "interpolation",
    ]

    private var usesActions: Bool { jsContext != nil && manifest.requires?.contains("actions") == true }

    func installActions(_ def: (String, Any) -> Void) {
        let add: @convention(block) (JSValue, JSValue) -> Void = { [weak self] spec, fn in
            MainActor.assumeIsolated { self?.addAction(Self.text(spec) ?? "", fn) }
        }
        def("actionAdd", add)

        let run: @convention(block) (JSValue, JSValue, JSValue, JSValue) -> Void = { [weak self] name, arguments, resolve, reject in
            MainActor.assumeIsolated {
                let name = Self.text(name) ?? "", json = Self.text(arguments) ?? ""
                self?.answer(resolve, reject) { plugin in
                    guard plugin.usesActions else { throw ActionError("unavailable", "manifest.json 的 requires 里没有 \"actions\"") }
                    guard Self.callable.contains(name) else { throw ActionError("unavailable", "模块不能调用动作 \(name.prefix(100))") }
                    guard let arguments = try? JSONDecoder().decode(PlayerAction.Arguments.self, from: Data(json.utf8)) else {
                        throw ActionError.invalid("动作的参数应为对象")
                    }
                    // Its result stays here: that of a screenshot names a folder of the user's.
                    _ = try await PlayerActions.shared.perform(name, arguments)
                    return "null"
                }
            }
        }
        def("actionRun", run)
    }

    private func addAction(_ json: String, _ fn: JSValue) {
        guard usesActions else { return refuse("actions.add: \"actions\" is missing in requires") }
        guard isStarting, let context else { return refuse("actions.add: only while the script starts") }
        do {
            let action = try makeAction(JSONDecoder().decode(ActionSpec.self, from: Data(json.utf8)), fn)
            guard !PlayerActions.shared.has(action.name) else { return refuse("actions.add: \(action.name) is there already") }
            guard PlayerActions.shared.list.count(where: { $0.owner == manifest.id }) < Self.maxActions else {
                return refuse("actions.add: at most \(Self.maxActions) actions")
            }
            context.add(action)
        } catch let error as ActionError {
            refuse("actions.add: \(error.message)")
        } catch {
            refuse("actions.add: needs a name, a summary, and parameters and phrases as documented")
        }
    }

    private func makeAction(_ spec: ActionSpec, _ fn: JSValue) throws -> PlayerAction {
        guard HostAccess.isPageId(spec.name) else { throw ActionError.invalid("name 只能用小写字母、数字、_ 和 -，以字母开头，最多 40 个字符") }
        guard (1...200).contains(spec.summary.count) else { throw ActionError.invalid("summary 应为 1 到 200 个字") }
        let parameters = spec.parameters ?? [], phrases = spec.phrases ?? []
        guard parameters.count <= 8, Set(parameters.map(\.name)).count == parameters.count, phrases.count <= 16 else {
            throw ActionError.invalid("最多 8 个不同名的参数和 16 句说法")
        }
        guard let certainty = spec.certainty.map(PlayerAction.Certainty.init(rawValue:)) ?? .usual else {
            throw ActionError.invalid("certainty 只能是 usual 或 high")
        }
        // The id in front: no module can take the name of what the player does itself.
        let action = PlayerAction(
            "\(manifest.id).\(spec.name)", summary: spec.summary, parameters: try parameters.map(Self.parameter), certainty: certainty,
            phrases: phrases.map { PlayerAction.Phrase($0.text, $0.arguments) }) { [weak self] arguments in
                guard let self else { throw Self.gone }
                return try await self.runAction(fn, arguments)
            }
        for phrase in action.phrases {
            guard (2...20).contains(phrase.text.count) else { throw ActionError.invalid("每句说法应为 2 到 20 个字") }
            try action.check(phrase.arguments)
        }
        return action
    }

    private static func parameter(_ spec: ActionSpec.Parameter) throws -> ActionParameter {
        guard HostAccess.isKey(spec.name), let kind = ActionParameter.Kind(rawValue: spec.type) else {
            throw ActionError.invalid("参数要有 name，type 只能是 bool、number、integer 或 string")
        }
        let least = spec.min ?? -1e9, most = spec.max ?? 1e9
        guard least <= most else { throw ActionError.invalid("参数 \(spec.name) 的 min 大于 max") }
        return ActionParameter(spec.name, kind, isRequired: spec.required ?? false, help: String((spec.help ?? "").prefix(200)),
                               range: kind == .number || kind == .integer ? least...most : nil, options: spec.options)
    }

    private static let gone = ActionError("unavailable", "这个动作所属的模块已经关闭")

    /// The prelude hands `done` the JSON of the result, or null and what went wrong.
    private func runAction(_ fn: JSValue, _ arguments: PlayerAction.Arguments) async throws -> ActionValue {
        guard jsContext != nil else { throw Self.gone }
        let (answers, reply) = AsyncStream.makeStream(of: ActionReply.self), id = UUID()
        let done: @convention(block) (JSValue, JSValue) -> Void = { json, problem in
            MainActor.assumeIsolated { _ = reply.yield(ActionReply(json: Self.text(json), problem: Self.text(problem))) }
        }
        let json = String(decoding: try JSONEncoder().encode(arguments), as: UTF8.self)
        actionReplies[id] = reply
        call(fn, [json, done])
        let timer = Task {
            try? await Task.sleep(for: .seconds(30))
            reply.finish()
        }
        defer {
            timer.cancel()
            actionReplies[id] = nil
        }
        for await answer in answers {
            guard jsContext != nil else { throw Self.gone }
            if let problem = answer.problem { throw ActionError("module_failed", String(problem.prefix(300))) }
            guard let json = answer.json, json.utf8.count <= 1 << 20 else { return .null }
            return (try? JSONDecoder().decode(ActionValue.self, from: Data(json.utf8))) ?? .null
        }
        throw jsContext == nil ? Self.gone : ActionError("timeout", "模块 30 秒内没有完成这个动作")
    }
}
