import Foundation
import ArohaPlayer

/// An action somebody asked for.
struct SpokenCommand: Equatable {
    var action: String
    var arguments: PlayerAction.Arguments
    /// The phrase it was taken for.
    var phrase: String
}

/// Finds the action for a short utterance by the phrases in the table and what `CommandLexicon` adds to them. They are
/// compared by how they sound, because the recognition often writes another character of the same sound; when nothing
/// sounds the same, by what an accent may make of it. A number in a phrase stands for any number.
struct CommandMatcher {
    struct Template {
        /// The argument a number in the phrase stands for, negative for `sign` -1.
        struct Slot { var name: String; var kind: SpokenNumber.Kind; var sign: Double }

        var command: SpokenCommand
        var certainty: PlayerAction.Certainty
        /// From the table itself, not from the lexicon.
        var isMain: Bool
        var head: [Syllable]
        var slot: Slot?
        var tail: [Syllable]
    }

    let templates: [Template]
    /// What the recognition should expect.
    var hints: [String] { templates.filter(\.isMain).map(\.command.phrase) }

    init(_ actions: [PlayerAction]) {
        // Those of script modules have a dot in their name. They come last: what the player says itself stays the player's.
        let ordered = actions.filter { !$0.name.contains(".") } + actions.filter { $0.name.contains(".") }
        templates = ordered.flatMap { action in
            action.phrases.flatMap { phrase in
                [Self.template(phrase.text, phrase, action, isMain: true)]
                    + (CommandLexicon.sayings[phrase.text] ?? []).map { Self.template($0, phrase, action, isMain: false) }
            }
        }
    }

    private static func template(_ saying: String, _ phrase: PlayerAction.Phrase, _ action: PlayerAction, isMain: Bool) -> Template {
        let text = plain(saying)
        var template = Template(command: SpokenCommand(action: action.name, arguments: phrase.arguments, phrase: phrase.text),
                                certainty: action.certainty, isMain: isMain, head: text.map(syllable), slot: nil, tail: [])
        for (name, value) in phrase.arguments {
            guard let number = value.number, number != 0 else { continue }
            for kind in [SpokenNumber.Kind.duration, .number] {
                guard let found = SpokenNumber.find(kind, in: text, where: { $0 == abs(number) }) else { continue }
                template.head = text[..<found.range.lowerBound].map(syllable)
                template.tail = text[found.range.upperBound...].map(syllable)
                template.slot = .init(name: name, kind: kind, sign: number < 0 ? -1 : 1)
                break
            }
        }
        return template
    }

    func match(_ text: String) -> SpokenCommand? {
        let all = Self.variants(Self.plain(text)).map { ($0, $0.map(Self.syllable)) }
        for isNear in [false, true] {
            for (said, syllables) in all {
                for template in templates {
                    if let command = Self.fit(said, syllables, template, isNear: isNear) { return command }
                }
            }
        }
        return nil
    }

    private static func fit(_ said: [Character], _ syllables: [Syllable], _ template: Template, isNear: Bool) -> SpokenCommand? {
        let head = template.head.count, fixed = head + template.tail.count, end = said.count - template.tail.count
        guard template.slot == nil ? said.count == fixed : end > head else { return nil }
        // What takes the viewer away from the film has to be the same down to the tone.
        let isExact = template.certainty == .high
        if isNear, isExact || fixed < 2 { return nil }
        // The more there is besides, the less one syllable matters. A number is a lot.
        let isWide = template.slot != nil || fixed >= 4
        var left = isNear ? max(1, fixed / 2) : 0
        for (one, other) in [(syllables[..<head], template.head), (syllables[end...], template.tail)] {
            for (a, b) in zip(one, other) where isExact ? a.toned != b.toned : a.sound != b.sound {
                guard left > 0, isWide ? a.wide == b.wide : a.near == b.near else { return nil }
                left -= 1
            }
        }
        guard let slot = template.slot else { return template.command }
        // "十二分版" is "十二分半".
        let middle = String(zip(said[head..<end], syllables[head..<end]).map { $1.sound == "ban" ? "半" : $0 })
        guard let value = slot.kind == .duration ? SpokenNumber.duration(middle) : SpokenNumber.number(middle) else { return nil }
        var command = template.command
        command.arguments[slot.name] = .number(value * slot.sign)
        return command
    }

    /// Whether the film itself has just said it: `lines` are its latest subtitles.
    static func isInFilm(_ text: String, _ lines: [String]) -> Bool {
        let said = plain(text).map { syllable($0).sound }
        guard !said.isEmpty else { return false }
        return lines.contains { line in
            let line = plain(line).map { syllable($0).sound }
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

    private static let before = ["嗯", "啊", "哎", "喂", "好", "那", "那个", "请", "麻烦", "帮忙", "帮我", "给我", "你", "先", "就", "再", "快", "我要", "我想",
                                 "可以", "能不能", "please"].map(Array.init)
    private static let after = ["吧", "啊", "呀", "哦", "呗", "嘛", "呢", "哈", "啦", "谢谢", "一下", "好吗", "行吗", "可以吗", "好不好", "please"].map(Array.init)

    /// The text itself, then without the small words around it, up to two on each side. Something said twice counts once.
    static func variants(_ text: [Character]) -> [[Character]] {
        var fronts = [text]
        for times in [2, 3] where text.count >= times * 2 && text.count % times == 0 {
            let once = text.prefix(text.count / times)
            if (1..<times).allSatisfy({ text[($0 * once.count)..<(($0 + 1) * once.count)].elementsEqual(once) }) { fronts.append(Array(once)) }
        }
        for _ in 0..<2 { fronts += fronts.flatMap { text in before.filter { text.starts(with: $0) }.map { Array(text.dropFirst($0.count)) } } }
        var all = fronts
        for _ in 0..<2 { all += all.flatMap { text in after.filter { text.suffix($0.count).elementsEqual($0) }.map { Array(text.dropLast($0.count)) } } }
        var seen: Set<[Character]> = []
        return all.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    // MARK: Sound

    /// How a character is said, from strict to loose. Anything but a Chinese character is only itself.
    final class Syllable: Sendable {
        let toned: String
        /// Without the tone, and without what many speakers don't tell apart: zh and z, ing and in.
        let sound: String
        /// Also without what an accent or a bad microphone changes: n and l, f and h, b and p, d and t, g and k, an and ang.
        let near: String
        /// Also j, q and x, z, c and s, r and l are one.
        let wide: String

        init(_ character: Character) {
            let itself = String(character)
            guard character.unicodeScalars.contains(where: \.properties.isIdeographic),
                  let toned = itself.applyingTransform(.mandarinToLatin, reverse: false),
                  var sound = toned.applyingTransform(.stripDiacritics, reverse: false) else {
                self.toned = itself
                self.sound = itself
                near = itself
                wide = itself
                return
            }
            for (from, to) in [("zh", "z"), ("ch", "c"), ("sh", "s")] where sound.hasPrefix(from) { sound = to + sound.dropFirst(2) }
            if sound.hasSuffix("ing") || sound.hasSuffix("eng") { sound.removeLast() }
            var near = Self.replacing(sound, ["n": "l", "h": "f", "p": "b", "t": "d", "k": "g"])
            if near.hasSuffix("ang") { near.removeLast() }
            self.toned = toned
            self.sound = sound
            self.near = near
            wide = Self.replacing(near, ["q": "j", "x": "j", "c": "z", "s": "z", "r": "l"])
        }

        private static func replacing(_ sound: String, _ initials: [Character: String]) -> String {
            guard let first = sound.first, let other = initials[first] else { return sound }
            return other + sound.dropFirst()
        }
    }

    nonisolated(unsafe) private static let known: NSCache<NSString, Syllable> = NSCache()

    static func syllable(_ character: Character) -> Syllable {
        let key = String(character) as NSString
        if let syllable = known.object(forKey: key) { return syllable }
        let syllable = Syllable(character)
        known.setObject(syllable, forKey: key)
        return syllable
    }
}
