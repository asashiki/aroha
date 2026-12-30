import Foundation
import ArohaCore
import ArohaPlayer

/// Asks Jev when no phrase fits. It picks the kind of command; a number is read from the text here.
struct JevChooser {
    /// Below either, nothing is done.
    static let sureness = 0.8

    var service: DecisionService

    /// Never something that takes the viewer away from the film: that has to be said as it is in the table.
    static func options(_ templates: [CommandMatcher.Template]) -> [String: CommandMatcher.Template] {
        Dictionary(uniqueKeysWithValues: templates.filter { $0.isMain && $0.certainty == .usual }.enumerated().map { ("c\($0.offset)", $0.element) })
    }

    func choose(_ text: String, _ templates: [CommandMatcher.Template]) async throws -> SpokenCommand? {
        let options = Self.options(templates)
        guard !options.isEmpty else { return nil }
        let answer = try await service.choose(
            ["said": text], question: "观众对视频播放器说了 `said`（语音识别的结果，可能有同音错字）。他想要哪个操作？",
            options: options.mapValues { "相当于说「\($0.command.phrase)」" + ($0.slot == nil ? "" : "，数字可以不同") },
            condition: "`said` 是对视频播放器下的命令，而不是闲聊、对别人说的话或影片里的台词")
        guard answer.condition >= Self.sureness, answer.likelihood >= Self.sureness, let template = options[answer.choice] else { return nil }
        return Self.command(template, text)
    }

    /// The number that was said, else the one of the phrase.
    static func command(_ template: CommandMatcher.Template, _ text: String) -> SpokenCommand {
        var command = template.command
        if let slot = template.slot, let found = SpokenNumber.find(slot.kind, in: CommandMatcher.plain(text)) {
            command.arguments[slot.name] = .number(found.value * slot.sign)
        }
        return command
    }
}
