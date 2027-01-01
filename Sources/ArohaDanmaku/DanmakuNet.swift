import ArohaCore
import Foundation

// Ported from v1 ArohaDanmaku.swift (network + matching, logic unchanged).

/// One comment: when (video seconds), how (1 scroll, 4 bottom, 5 top), its colour (0xRRGGBB) and text.
public struct DanmakuComment: Sendable, Hashable, Identifiable {
    public let id: Int
    public let time: Double
    public let mode: Int
    public let color: Int
    public let text: String
}

/// What the player plays, as the danmaku match needs it.
struct DanmakuTarget: Equatable, Sendable {
    var key: String          // series (or movie) key on its server, plus the season; picks made before works existed use it
    var series: String
    var original: String?
    var season: Int
    var episode: Int?
    var movie: Bool

    var query: String {
        guard !movie, let episode else { return series }
        return String(format: "%@ S%02dE%02d", series, season, episode)
    }
}

/// Where comments come from. By default the dandanplay mirror run by danmaku-anywhere
/// (https://github.com/Mr-Quin/danmaku-anywhere), so a fresh download has danmaku with nothing to set up.
/// A self-hosted danmu_api relay (huangxd-/danmu_api, dandanplay-compatible) in
/// `~/Library/Application Support/Aroha/danmu_relay.json` (0600: `url`, `token`) takes over when present;
/// when it can't be reached, the mirror steps in.
public enum DanmakuSource: Equatable, Sendable {
    case relay(url: String, token: String?)
    case dandanMirror

    static let mirrorBase = "https://api.danmaku.weeblify.app/ddp/v1"

    private struct RelayFile: Decodable { let url: String; let token: String? }

    public static func preferred() -> DanmakuSource {
        guard let data = try? Data(contentsOf: ArohaPaths.appSupport.appendingPathComponent("danmu_relay.json")), let c = try? JSONDecoder().decode(RelayFile.self, from: data),
              !c.url.trimmingCharacters(in: .whitespaces).isEmpty else { return .dandanMirror }
        return .relay(url: c.url, token: c.token)
    }

    /// Saved manual matches hold source-specific anime ids, so each source keeps its own file.
    var matchesFileName: String {
        switch self {
        case .relay: return "danmaku_matches.json"
        case .dandanMirror: return "danmaku_matches_ddp.json"
        }
    }
}

public enum DanmakuRelay {
    enum Failure: LocalizedError {
        case badURL, http(Int), offline(String)
        var errorDescription: String? {
            switch self {
            case .badURL: return "弹幕服务地址无效"
            case .http(429): return "弹幕服务现在太忙，过一会儿再试"
            case .http(let c): return "弹幕服务返回 HTTP \(c)"
            case .offline(let m): return "连不上弹幕服务：\(m)"
            }
        }
        /// The relay itself is unusable (down, wrong token), as opposed to an answer about this title.
        var relayUnusable: Bool {
            switch self {
            case .offline, .badURL: return true
            case .http(let c): return c == 401 || c == 403 || c == 404 || c >= 500
            }
        }
    }

    /// Strict RFC 3986 unreserved set (CharacterSet.alphanumerics would let non-ASCII letters through).
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static func enc(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: unreserved) ?? s }

    static func url(_ src: DanmakuSource, _ path: String, query: [URLQueryItem]) -> URL? {
        let q = query.map { "\(enc($0.name))=\(enc($0.value ?? ""))" }.joined(separator: "&")
        let inner = q.isEmpty ? path : path + "?" + q
        switch src {
        case .relay(let url, let token):
            var base = url
            while base.hasSuffix("/") { base.removeLast() }
            if let token, !token.isEmpty { base += "/" + token }
            return URL(string: base + inner)
        case .dandanMirror:
            // The mirror forwards `path` (dandanplay's own path + query) to dandanplay.
            return URL(string: DanmakuSource.mirrorBase + "?path=" + enc(inner))
        }
    }

    static func request(_ src: DanmakuSource, _ path: String, query: [URLQueryItem] = [], body: [String: Any]? = nil,
                        timeout: TimeInterval = 25) async throws -> [String: Any] {
        guard let u = url(src, path, query: query) else { throw Failure.badURL }
        var r = URLRequest(url: u)
        r.timeoutInterval = timeout
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("Aroha/1.0 (+https://github.com/asashiki/aroha)", forHTTPHeaderField: "User-Agent")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: r) } catch { throw Failure.offline(error.localizedDescription) }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw Failure.http(code) }
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    public struct Episode: Identifiable, Hashable, Sendable { public let id: Int; public let title: String }
    public struct Anime: Identifiable, Hashable, Sendable { public let id: Int; public let title: String; public let type: String; public let episodes: [Episode] }

    /// Automatic match for what is playing: the relay's own matcher, or for the mirror a title/season-scored
    /// pick among dandanplay's search results (its file-name-only /match guesses wrong seasons and titles).
    static func match(_ t: DanmakuTarget, _ src: DanmakuSource) async throws -> (Int, String)? {
        var names = [t.series]
        if let o = t.original, !o.isEmpty, o != t.series { names.append(o) }
        switch src {
        case .relay:
            for name in names {
                var alt = t
                alt.series = name
                let j = try await request(src, "/api/v2/match", body: ["fileName": alt.query])
                if j["isMatched"] as? Bool == true, let m = (j["matches"] as? [[String: Any]])?.first, let id = m["episodeId"] as? Int {
                    return (id, "\(m["animeTitle"] as? String ?? "") · \(m["episodeTitle"] as? String ?? "")")
                }
            }
            return nil
        case .dandanMirror:
            // Search without an episode filter: later seasons are often numbered on from season 1
            // (第二季 starting at 第29话), so the episode is picked inside the chosen anime instead.
            // Every name's candidates are scored together: the localized name may only find season 1.
            var ranked: [(Anime, Int)] = []
            for name in names {
                let animes = try await search(name, episode: nil, src)
                ranked += DanmakuTitleMatch.ranked(animes, keyword: name, season: t.season, movie: t.movie)
                if let first = ranked.max(by: { $0.1 < $1.1 }), first.1 >= 130 { break }
            }
            for (anime, _) in ranked.sorted(by: { $0.1 > $1.1 }) {
                let ep = t.movie ? anime.episodes.first : DanmakuTitleMatch.episode(anime.episodes, number: t.episode ?? 1, season: t.season)
                if let ep { return (ep.id, "\(anime.title) · \(ep.title)") }
            }
            return nil
        }
    }

    /// Manual search: every anime matching `keyword`, with its episodes (only episode `episode` when given).
    static func search(_ keyword: String, episode: Int?, _ src: DanmakuSource) async throws -> [Anime] {
        var q = [URLQueryItem(name: "anime", value: keyword)]
        if let episode { q.append(URLQueryItem(name: "episode", value: String(episode))) }
        let j = try await request(src, src == .dandanMirror ? "/v2/search/episodes" : "/api/v2/search/episodes", query: q, timeout: 40)
        return (j["animes"] as? [[String: Any]] ?? []).compactMap { a in
            guard let id = a["animeId"] as? Int else { return nil }
            let eps = (a["episodes"] as? [[String: Any]] ?? []).compactMap { e -> Episode? in
                guard let eid = e["episodeId"] as? Int else { return nil }
                return Episode(id: eid, title: e["episodeTitle"] as? String ?? "")
            }
            return Anime(id: id, title: a["animeTitle"] as? String ?? "", type: a["type"] as? String ?? "", episodes: eps)
        }
    }

    /// An anime's episodes in order (a saved manual match, the next episode of it).
    static func episodes(anime: Int, _ src: DanmakuSource) async throws -> [Episode] {
        let j = try await request(src, src == .dandanMirror ? "/v2/bangumi/\(anime)" : "/api/v2/bangumi/\(anime)")
        let b = j["bangumi"] as? [String: Any] ?? [:]
        return (b["episodes"] as? [[String: Any]] ?? []).compactMap { e in
            guard let id = e["episodeId"] as? Int else { return nil }
            return Episode(id: id, title: e["episodeTitle"] as? String ?? "")
        }
    }

    static func comments(_ episodeId: Int, _ src: DanmakuSource) async throws -> [DanmakuComment] {
        let j = try await request(src, src == .dandanMirror ? "/v2/comment/\(episodeId)" : "/api/v2/comment/\(episodeId)", query: [
            URLQueryItem(name: "withRelated", value: "true"), URLQueryItem(name: "chConvert", value: "0"),
        ], timeout: 60)
        let list = j["comments"] as? [[String: Any]] ?? []
        var out: [DanmakuComment] = []
        out.reserveCapacity(list.count)
        for (i, c) in list.enumerated() {
            guard let p = (c["p"] as? String)?.split(separator: ","), p.count >= 3, let t = Double(p[0]),
                  let m = c["m"] as? String, !m.isEmpty else { continue }
            out.append(DanmakuComment(id: c["cid"] as? Int ?? i, time: t, mode: Int(p[1]) ?? 1, color: Int(p[2]) ?? 0xFFFFFF,
                                      text: m.replacingOccurrences(of: "\n", with: " ")))
        }
        return out.sorted { $0.time < $1.time }
    }
}

/// Picks the dandanplay anime that is the playing series and season: exact title first, then the season marker
/// (第二季 / Ⅱ / Season 2 / 2nd Season / trailing 2), then type (no 剧场版/OVA for an episode, and the reverse).
enum DanmakuTitleMatch {
    private static let cnDigits: [Character: Int] = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
    private static let romans = ["ii": 2, "iii": 3, "iv": 4, "vi": 6]

    /// NFKC (Ⅱ → II, full-width → ASCII), lower-cased.
    static func fold(_ s: String) -> String { s.precomposedStringWithCompatibilityMapping.lowercased() }

    /// Letters and digits only.
    static func squash(_ s: String) -> String {
        String(String.UnicodeScalarView(fold(s).unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    private static func number(_ s: Substring) -> Int? {
        if let n = Int(s) { return n }
        if s.count == 1, let c = s.first { return cnDigits[c] }
        if s.count == 2, s.first == "十", let c = s.last, let d = cnDigits[c] { return 10 + d }
        return nil
    }

    /// The season a title names, and the title without that marker.
    static func season(of title: String) -> (season: Int?, core: String) {
        let f = fold(title)
        let boundary = #"(?:(?<=[\s\p{Han}\p{Hiragana}\p{Katakana}])|^)"#
        let patterns = [
            #"第\s*([0-9一二三四五六七八九十]+)\s*[季期部]"#,
            #"season\s*([0-9]+)"#,
            #"([0-9]+)\s*(?:st|nd|rd|th)\s*season"#,
            boundary + #"s([0-9]+)\s*$"#,
            boundary + #"(ii|iii|iv|vi)\s*$"#,
            #"(?<=[\s\p{Han}\p{Hiragana}\p{Katakana}])([2-9])\s*$"#,
        ]
        for p in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: f, range: NSRange(f.startIndex..., in: f)),
                  let whole = Range(m.range, in: f), let g = Range(m.range(at: 1), in: f) else { continue }
            let token = f[g]
            guard let n = number(token) ?? romans[String(token)] else { continue }
            var core = f
            core.removeSubrange(whole)
            return (n, squash(core))
        }
        return (nil, squash(f))
    }

    private static let extraWords = ["剧场版", "劇場版", "ova", "oad", "特别篇", "特別篇", "总集篇", "總集篇", "movie"]

    /// Translations of one title often differ in a single character (加油中村君, 加油吧中村君). A number tells works apart.
    static func isNearly(_ a: String, _ b: String) -> Bool {
        guard min(a.count, b.count) >= 5, abs(a.count - b.count) <= 1 else { return false }
        let start = zip(a, b).prefix { $0 == $1 }.count
        let x = a.dropFirst(start), y = b.dropFirst(start)
        let end = zip(x.reversed(), y.reversed()).prefix { $0 == $1 }.count
        let left = [x.dropLast(end), y.dropLast(end)]
        return left.allSatisfy { $0.count <= 1 && !$0.contains(where: \.isNumber) }
    }

    static func score(title: String, type: String, keyword: String, season: Int, movie: Bool) -> Int? {
        let kw = Self.season(of: keyword).core
        let (s, core) = Self.season(of: title)
        guard !kw.isEmpty, !core.isEmpty else { return nil }
        var score: Int
        if core == kw { score = 100 }
        else if core.hasPrefix(kw) || kw.hasPrefix(core) { score = 55 }
        else if core.contains(kw) { score = 40 }
        else if isNearly(core, kw) { score = 80 }
        else { return nil }
        if !movie {
            if season <= 1 { score += s == nil || s == 1 ? 30 : -50 }
            else if s == season { score += 50 }
            else { score += s == nil ? -40 : -50 }
        }
        let f = fold(title)
        let extra = type == "movie" || type == "ova" || extraWords.contains { f.contains($0) }
        score += movie ? (extra ? 20 : -10) : (extra ? -40 : 0)
        return score
    }

    /// Confident candidates (with at least one episode) and their scores.
    static func ranked(_ animes: [DanmakuRelay.Anime], keyword: String, season: Int, movie: Bool) -> [(DanmakuRelay.Anime, Int)] {
        animes.compactMap { a in
            guard !a.episodes.isEmpty, let s = score(title: a.title, type: a.type, keyword: keyword, season: season, movie: movie),
                  s >= 70 else { return nil }
            return (a, s)
        }
    }

    /// The episode number a title names (第5话 / 第05集 / 5), if any.
    static func episodeNumber(_ title: String) -> Int? {
        let f = fold(title)
        for p in [#"第\s*([0-9]+)\s*[话話集回]"#, #"^\s*(?:ep|e)?\s*([0-9]+)(?:\s|$)"#] {
            if let re = try? NSRegularExpression(pattern: p),
               let m = re.firstMatch(in: f, range: NSRange(f.startIndex..., in: f)),
               let g = Range(m.range(at: 1), in: f), let n = Int(f[g]) { return n }
        }
        return nil
    }

    /// Episode `number` of one season's anime: by the number in its title, else (a later season numbered
    /// on from the first) by position among its numbered episodes.
    static func episode(_ eps: [DanmakuRelay.Episode], number: Int, season: Int) -> DanmakuRelay.Episode? {
        let numbered = eps.filter { episodeNumber($0.title) != nil }
        if let e = numbered.first(where: { episodeNumber($0.title) == number }) { return e }
        if season > 1, number >= 1, number <= numbered.count,
           let first = numbered.first.flatMap({ episodeNumber($0.title) }), first > 1 { return numbered[number - 1] }
        return nil
    }
}


/// Saved manual matches: work key (older: series key) → anime id (per source), so the next episodes match by position in
/// that anime.
enum DanmakuMatches {
    private static func file(_ src: DanmakuSource) -> URL {
        ArohaPaths.appSupport.appendingPathComponent(src.matchesFileName)
    }
    static func load(_ src: DanmakuSource) -> [String: Int] {
        (try? JSONDecoder().decode([String: Int].self, from: Data(contentsOf: file(src)))) ?? [:]
    }
    static func save(_ key: String, anime: Int, _ src: DanmakuSource) {
        var m = load(src)
        m[key] = anime
        let url = file(src)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(m).write(to: url, options: .atomic)
    }
}
