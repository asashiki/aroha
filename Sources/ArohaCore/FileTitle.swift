import Foundation

/// What the name of a video file says: `[LoliHouse] Sousou no Frieren - 03 [WebRip 1080p]` is episode 3 of
/// "Sousou no Frieren". Only clear cases are read. Any other name is a title as it stands.
struct FileTitle: Equatable {
    /// Of the show, for an episode.
    var title: String
    var isEpisode = false
    /// 1 unless the name gives another one.
    var season: Int?
    /// nil for what lies between two episodes, such as 12.5.
    var episode: Int?

    /// Four digits from 1900 on are a year.
    private static let number = #"(?<number>(?:1[0-8]\d\d|\d{1,3})(?:\.\d)?)(?:v\d)?(?:\s*END)?"#
    private static let episodes = [
        #"^(?<show>.+?)[\s-]*\bS(?<season>\d{1,2})\s?E(?<number>\d{1,4})(?!\d)"#,
        #"^(?<show>.+\S)\s+-\s+"# + number + #"\s*(?=[\[【(]|-\s|\d{3,4}p|$)"#,
        #"^(?<show>.+?)\s*[\[【]"# + number + #"[\]】]"#,
        #"^(?<show>.+?)[\s-]*第\s*"# + number + #"\s*[话話集回]"#,
        #"^(?<show>.+?)[\s-]*\b(?:EP\s?|E)"# + number + #"\b"#,
    ].map(pattern)
    private static let release = pattern(#"\b\d{3,4}p\b"#)
    private static let year = pattern(#"^(?<show>.+)[\s(]+(?:19|20)\d\d\b.*?\b\d{3,4}p\b"#)

    static func read(_ name: String) -> FileTitle {
        // `Title.S01E03.1080p` and `[Group]_Title_-_03`.
        let text = name.contains(" ") ? name : String(name.map { $0 == "." || $0 == "_" ? " " : $0 })
        for pattern in episodes {
            guard let found = parts(pattern, text), let show = found["show"].flatMap(bare) else { continue }
            return FileTitle(title: show, isEpisode: true, season: found["season"].flatMap { Int($0) } ?? 1,
                             episode: found["number"].flatMap { Int($0) })
        }
        guard parts(release, text) != nil else { return FileTitle(title: name) }
        return FileTitle(title: bare(parts(year, text)?["show"] ?? text) ?? name)
    }

    /// Without the group and the tags around it, nil when nothing else is there.
    private static func bare(_ text: String) -> String? {
        let text = text.replacingOccurrences(of: "★[^★]*★", with: "", options: .regularExpression)
        if let title = trimmed(text.replacingOccurrences(of: #"[\[【][^\]】]*[\]】]"#, with: " ", options: .regularExpression)) { return title }
        // `[Group][Title][03]`
        let tags = text.split { "[]【】".contains($0) }.compactMap { trimmed(String($0)) }
        return tags.count > 1 ? tags.last : nil
    }

    private static func trimmed(_ text: String) -> String? {
        let text = text.split(separator: " ").joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: "- "))
        return text.isEmpty ? nil : text
    }

    private static func pattern(_ text: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: text, options: .caseInsensitive)
    }

    private static func parts(_ pattern: NSRegularExpression, _ text: String) -> [String: String]? {
        guard let match = pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return ["show", "season", "number"].reduce(into: [:]) { found, name in
            if let range = Range(match.range(withName: name), in: text) { found[name] = String(text[range]) }
        }
    }
}
