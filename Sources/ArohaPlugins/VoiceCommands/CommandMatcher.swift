import Foundation
import ArohaPlayer

/// An action somebody asked for.
struct SpokenCommand: Equatable {
    var action: String
    var arguments: PlayerAction.Arguments
    /// The phrase it was taken for.
    var phrase: String
}

/// Finds the action for a short utterance by the phrases in the table. They are compared by how they sound, because the
/// recognition often writes another character of the same sound. A number in a phrase stands for any number.
struct CommandMatcher {
    struct Template {
        /// The argument a number in the phrase stands for, negative for `sign` -1.
        struct Slot { var name: String; var kind: SpokenNumber.Kind; var sign: Double }

        var command: SpokenCommand
        var certainty: PlayerAction.Certainty
        var head: [Character]
        var slot: Slot?
        var tail: [Character]
    }

    let templates: [Template]
    /// What the recognition should expect.
    var hints: [String] { templates.map(\.command.phrase) }

    init(_ actions: [PlayerAction]) {
        templates = actions.flatMap { action in
            action.phrases.map { phrase in
                let text = Array(phrase.text)
                var template = Template(command: SpokenCommand(action: action.name, arguments: phrase.arguments, phrase: phrase.text),
                                        certainty: action.certainty, head: text, slot: nil, tail: [])
                for (name, value) in phrase.arguments {
                    guard let number = value.number, number != 0 else { continue }
                    let fits = { (found: Double) in found == abs(number) }
                    for kind in [SpokenNumber.Kind.duration, .number] {
                        guard let found = SpokenNumber.find(kind, in: text, where: fits) else { continue }
                        template.head = Array(text[..<found.range.lowerBound])
                        template.tail = Array(text[found.range.upperBound...])
                        template.slot = .init(name: name, kind: kind, sign: number < 0 ? -1 : 1)
                        break
                    }
                }
                return template
            }
        }
    }

    func match(_ text: String) -> SpokenCommand? {
        for said in Self.variants(Self.plain(text)) {
            let sound = said.map(Self.sound)
            for template in templates {
                // What takes the viewer away from the film has to be there character by character.
                let isExact = template.certainty == .high
                func same(_ part: ArraySlice<Character>, _ sounds: ArraySlice<String>, _ wanted: [Character]) -> Bool {
                    part.count == wanted.count && (isExact ? part.elementsEqual(wanted) : sounds.elementsEqual(wanted.lazy.map(Self.sound)))
                }
                let head = template.head.count, tail = template.tail.count
                guard let slot = template.slot else {
                    if same(said[...], sound[...], template.head) { return template.command }
                    continue
                }
                let end = said.count - tail
                guard end > head, same(said[..<head], sound[..<head], template.head), same(said[end...], sound[end...], template.tail) else { continue }
                // "十二分版" is "十二分半".
                let middle = String(said[head..<end].map { Self.sound($0) == "ban" ? "半" : $0 })
                guard let value = slot.kind == .duration ? SpokenNumber.duration(middle) : SpokenNumber.number(middle) else { continue }
                var command = template.command
                command.arguments[slot.name] = .number(value * slot.sign)
                return command
            }
        }
        return nil
    }

    /// Whether the film itself has just said it: `lines` are its latest subtitles.
    static func isInFilm(_ text: String, _ lines: [String]) -> Bool {
        let said = plain(text).map(sound)
        guard !said.isEmpty else { return false }
        return lines.contains { line in
            let line = plain(line).map(sound)
            return line.count >= said.count && (0...(line.count - said.count)).contains { line[$0..<$0 + said.count].elementsEqual(said) }
        }
    }

    // MARK: Text

    /// Without punctuation and spaces.
    static func plain(_ text: String) -> [Character] {
        let characters = Array(text.lowercased())
        return characters.indices.filter { index in
            let character = characters[index]
            // The point of "1.5".
            if character == "." { return index > 0 && index + 1 < characters.count && characters[index - 1].isNumber && characters[index + 1].isNumber }
            return character.isLetter || character.isNumber
        }.map { characters[$0] }
    }

    private static let before = ["嗯", "啊", "哎", "那个", "请", "麻烦", "帮忙", "帮我", "给我", "你", "先", "就"].map(Array.init)
    private static let after = ["吧", "啊", "呀", "哦", "呗", "嘛", "呢", "谢谢", "一下"].map(Array.init)

    /// The text itself, then without the small words around it, up to two on each side.
    static func variants(_ text: [Character]) -> [[Character]] {
        var fronts = [text]
        for _ in 0..<2 { fronts += fronts.flatMap { text in before.filter { text.starts(with: $0) }.map { Array(text.dropFirst($0.count)) } } }
        var all = fronts
        for _ in 0..<2 { all += all.flatMap { text in after.filter { text.suffix($0.count).elementsEqual($0) }.map { Array(text.dropLast($0.count)) } } }
        var seen: Set<[Character]> = []
        return all.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    nonisolated(unsafe) private static let sounds: NSCache<NSString, NSString> = NSCache()

    /// Pinyin without the tone, and without what many speakers don't tell apart: zh and z, ing and in.
    static func sound(_ character: Character) -> String {
        let key = String(character) as NSString
        if let known = sounds.object(forKey: key) { return known as String }
        var sound = String(character)
        if character.unicodeScalars.contains(where: \.properties.isIdeographic) {
            sound = sound.applyingTransform(.mandarinToLatin, reverse: false)?.applyingTransform(.stripDiacritics, reverse: false) ?? sound
            for (from, to) in [("zh", "z"), ("ch", "c"), ("sh", "s")] where sound.hasPrefix(from) { sound = to + sound.dropFirst(2) }
            if sound.hasSuffix("ing") || sound.hasSuffix("eng") { sound.removeLast() }
        }
        sounds.setObject(sound as NSString, forKey: key)
        return sound
    }
}
