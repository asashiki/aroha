import Foundation
import ArohaCore
import ArohaPlayer

/// Asks Jev when no phrase fits. It picks the kind of command; a number is read from the text here.
struct JevChooser {
    /// Below either, nothing is done. Measured: talk that is no command stays under 0.3 for the condition, commands in
    /// free words mostly reach 0.6 and more.
    static let sureness = 0.6, meant = 0.5

    /// All phrases that stand for the same wish. Offered one by one, they would share the likelihood between them.
    struct Option {
        /// Those of the table first, then those of the lexicon.
        var templates: [CommandMatcher.Template]

        var description: String {
            let phrases = templates.filter(\.isMain).map { "「\($0.command.phrase)」" }.joined()
            return "相当于说" + phrases + (templates.contains { $0.slot != nil } ? "，数字可以不同" : "")
        }

        /// With the number that was said. Without one, only what can be said without: nobody means "跳到十分钟" by chance.
        func command(_ text: String) -> SpokenCommand? {
            let said = JevChooser.counted(CommandMatcher.plain(text))
            for template in templates {
                guard let slot = template.slot, let found = SpokenNumber.find(slot.kind, in: said) else { continue }
                var command = template.command
                command.arguments[slot.name] = .number(found.value * slot.sign)
                return command
            }
            return templates.first { $0.slot == nil }?.command
        }
    }

    var service: DecisionService

    /// Never something that takes the viewer away from the film: that has to be said as it is in the table.
    static func options(_ templates: [CommandMatcher.Template]) -> [String: Option] {
        let usual = templates.filter { $0.certainty == .usual }
        // Arguments that go both ways, such as seconds to skip: only the direction tells two wishes apart.
        let signed = Set(usual.flatMap { template in
            template.command.arguments.filter { ($0.value.number ?? 0) < 0 }.map { template.command.action + " " + $0.key }
        })
        func wish(_ template: CommandMatcher.Template) -> String {
            let command = template.command
            return ([command.action] + command.arguments.sorted { $0.key < $1.key }.map { name, value in
                guard let number = value.number else { return "\(name) \(value)" }
                if signed.contains(command.action + " " + name) { return "\(name) \(number < 0 ? "-" : "+")" }
                return template.slot?.name == name ? "\(name) any" : "\(name) \(number)"
            }).joined(separator: " ")
        }
        var order: [String] = [], groups: [String: Option] = [:], wishes: [String: String] = [:]
        for template in usual where template.isMain {
            let wish = wish(template)
            wishes[template.command.action + " " + template.command.phrase] = wish
            if groups[wish] == nil { order.append(wish) }
            groups[wish, default: Option(templates: [])].templates.append(template)
        }
        for template in usual where !template.isMain {
            guard let wish = wishes[template.command.action + " " + template.command.phrase] else { continue }
            groups[wish]?.templates.append(template)
        }
        return Dictionary(uniqueKeysWithValues: order.enumerated().map { ("c\($0.offset)", groups[$0.element]!) })
    }

    func choose(_ text: String, _ templates: [CommandMatcher.Template]) async throws -> SpokenCommand? {
        let options = Self.options(templates)
        guard !options.isEmpty else { return nil }
        let answer = try await service.choose(
            ["said": text], question: "观众对视频播放器说了 `said`（语音识别的结果，可能有同音错字）。他想要哪个操作？",
            options: options.mapValues(\.description),
            condition: "`said` 是对视频播放器下的命令，而不是闲聊、对别人说的话或影片里的台词")
        guard answer.condition >= Self.meant, answer.likelihood >= Self.sureness else { return nil }
        return options[answer.choice]?.command(text)
    }

    /// Without the "一" that counts nothing: "快一点", "看一下". That of "一点五" stays.
    static func counted(_ text: [Character]) -> [Character] {
        text.indices.filter { index in
            guard text[index] == "一", index + 1 < text.count else { return true }
            if text[index + 1] == "点" { return index + 2 < text.count && SpokenNumber.number(String(text[index + 2])) != nil }
            return !"下些会段幕个句直起".contains(text[index + 1])
        }.map { text[$0] }
    }
}
