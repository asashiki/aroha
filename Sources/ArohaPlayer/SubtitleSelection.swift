import Foundation
import CryptoKit
import ArohaCore

/// Track numbers only identify streams in a single file. Save the two roles separately:
/// a missing track in this episode must not erase either preference.
struct SubtitleSelection {
    private struct Preference: Codable {
        var bottom: Choice
        var top: Choice
    }

    private enum Choice: Codable {
        case off
        case track(Match)

        init(_ track: Track?) {
            if let track { self = .track(Match(track)) } else { self = .off }
        }

        func resolve(in tracks: [Track]) -> Track? {
            guard case .track(let desired) = self else { return nil }
            return tracks.compactMap { track -> (Track, Int)? in
                let candidate = Match(track)
                guard desired.language != nil ? desired.language == candidate.language
                    : desired.title != nil && desired.title == candidate.title else { return nil }
                // Don't substitute a signs-only track for dialogue.
                guard desired.signsOnly == candidate.signsOnly else { return nil }
                let score = (desired.title == candidate.title ? 8 : 0)
                    + (desired.script == candidate.script ? 4 : 0)
                    + (desired.external == candidate.external ? 2 : 0)
                    + (desired.codec == candidate.codec ? 1 : 0)
                return (track, score)
            }.max { $0.1 < $1.1 }?.0
        }
    }

    private struct Match: Codable {
        let language: String?
        let title: String?
        let script: String?
        let signsOnly: Bool
        let external: Bool
        let codec: String?

        init(_ track: Track) {
            let label = (track.title ?? "").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let code = (track.language ?? "").lowercased().replacingOccurrences(of: "_", with: "-")
            let words = Set(label.split(whereSeparator: { !$0.isLetter }).map(String.init))
            let aliases: [(String, [String], [String])] = [
                ("zh", ["zh", "chi", "zho", "chs", "cht", "sc", "tc", "chinese"], ["中文", "简中", "繁中", "简体", "繁體", "簡體", "繁体", "中英", "中字"]),
                ("en", ["en", "eng", "english"], ["英文", "英语"]),
                ("ja", ["ja", "jpn", "japanese"], ["日文", "日语", "日本語"]),
                ("ko", ["ko", "kor", "korean"], ["韩文", "韩语"]),
                ("fr", ["fr", "fra", "fre", "french"], ["法语"]),
                ("es", ["es", "spa", "spanish"], ["西班牙语"]),
                ("de", ["de", "deu", "ger", "german"], ["德语"])
            ]
            let base = String(code.prefix(while: { $0 != "-" }))
            if ["", "und", "unknown", "mul", "zxx"].contains(base) {
                language = aliases.first { _, codes, labels in
                    !words.isDisjoint(with: codes) || labels.contains(where: label.contains)
                }?.0
            } else {
                language = aliases.first { $0.1.contains(base) }?.0 ?? base
            }
            let text = code + " " + label
            if ["hant", "cht", "zh-tw", "zh-hk", "繁"].contains(where: text.contains) || base == "tc" {
                script = "Hant"
            } else if ["hans", "chs", "zh-cn", "简", "簡"].contains(where: text.contains) || base == "sc" {
                script = "Hans"
            } else { script = nil }
            title = label.isEmpty ? nil : SubtitleSelection.digest(label)
            signsOnly = ["forced", "signs only", "仅标识", "仅招牌"].contains(where: label.contains)
            external = track.isExternal
            codec = track.codec
        }
    }

    /// Also stored inside a saved `Match`: a different value would forget every remembered track.
    private static func digest(_ value: String) -> String {
        Data(SHA256.hash(data: Data(value.utf8))).base64EncodedString()
    }

    private static func key(_ identity: String) -> String { "subtitle.pair." + digest(identity) }

    /// Where the choice is saved, then the places an earlier one may still be read from.
    private var keys = [String]()
    private var preference: Preference?
    private var knownTracks = [Track]()
    private var addedFile: String?
    private var originalPrimary: Int?

    init(request: PlaybackRequest? = nil) {
        guard let request, !PlayerModel.isRehearsal else { return }
        if let item = request.item {
            let series = item.seriesId.flatMap { $0.isEmpty ? nil : $0 }
            keys = WorkStore.shared.settingKeys(for: item, perSeason: false,
                                                legacy: item.ref.serverId + "/" + (series ?? item.ref.itemId)).map(Self.key)
        } else if request.url.isFileURL {
            keys = [Self.key(request.url.standardizedFileURL.path)]
        }
        for key in keys {
            guard let data = Settings.defaults.data(forKey: key),
                  let saved = try? JSONDecoder().decode(Preference.self, from: data) else { continue }
            preference = saved
            break
        }
    }

    mutating func remember(primary: Track?, secondary: Track?, editingPrimary: Bool) {
        guard let key = keys.first else { return }
        var pair = preference ?? Preference(bottom: Choice(primary), top: Choice(secondary))
        if editingPrimary {
            pair.bottom = Choice(primary)
            if let primary, pair.top.resolve(in: [primary]) != nil, secondary == nil { pair.top = .off }
        } else {
            pair.top = Choice(secondary)
        }
        preference = pair
        if let data = try? JSONEncoder().encode(pair) { Settings.defaults.set(data, forKey: key) }
    }

    mutating func addingFile(title: String) { addedFile = title }

    mutating func restore(tracks: [Track], reset: Bool = false) -> (primary: Int?, secondary: Int?)? {
        let subtitles = tracks.filter { $0.kind == .subtitle }
        let signature = subtitles.map { var t = $0; t.isSelected = false; return t }
        let primary = subtitles.first(where: \.isSelected)
        if reset {
            for key in keys { Settings.defaults.removeObject(forKey: key) }
            preference = nil
            addedFile = nil
            return (originalPrimary, nil)
        }
        guard !subtitles.isEmpty, signature != knownTracks else { return nil }
        if knownTracks.isEmpty { originalPrimary = primary?.id }
        knownTracks = signature
        if let addedFile, let newTrack = subtitles.first(where: { $0.isExternal && $0.title == addedFile }) {
            self.addedFile = nil
            remember(primary: newTrack, secondary: nil, editingPrimary: true)
        }
        guard let preference else { return nil }
        let lower = preference.bottom.resolve(in: subtitles)
        let upper = preference.top.resolve(in: subtitles.filter { $0.id != lower?.id })
        if lower == nil && upper == nil, case .track = preference.bottom {
            // Neither saved language present. Let the source/global default take over for this file.
            return (primary?.id, nil)
        }
        return (lower?.id, upper?.id)
    }
}
