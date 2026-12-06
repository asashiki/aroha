#if os(macOS)
import AppKit
import Foundation
import Observation
import PlezyKit
import SwiftUI

/// One comment: when (video seconds), how (1 scroll, 4 bottom, 5 top), its colour (0xRRGGBB) and text.
struct DanmakuComment: Sendable, Hashable, Identifiable {
    let id: Int
    let time: Double
    let mode: Int
    let color: Int
    let text: String
}

/// What the player plays, as the danmaku match needs it.
struct DanmakuTarget: Equatable, Sendable {
    var key: String          // series (or movie) key on its server, plus the season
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
enum DanmakuSource: Equatable, Sendable {
    case relay(url: String, token: String?)
    case dandanMirror

    static let mirrorBase = "https://api.danmaku.weeblify.app/ddp/v1"

    private struct RelayFile: Decodable { let url: String; let token: String? }

    static func preferred() -> DanmakuSource {
        let file = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Aroha/danmu_relay.json")
        guard let data = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(RelayFile.self, from: data),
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

enum DanmakuRelay {
    enum Failure: LocalizedError {
        case badURL, http(Int), offline(String)
        var errorDescription: String? {
            switch self {
            case .badURL: return "弹幕服务地址无效"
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

    struct Episode: Identifiable, Hashable, Sendable { let id: Int; let title: String }
    struct Anime: Identifiable, Hashable, Sendable { let id: Int; let title: String; let type: String; let episodes: [Episode] }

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

// BEGIN DanmakuTitleMatch (pure; also compiled standalone by the matcher check)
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

    static func score(title: String, type: String, keyword: String, season: Int, movie: Bool) -> Int? {
        let kw = Self.season(of: keyword).core
        let (s, core) = Self.season(of: title)
        guard !kw.isEmpty, !core.isEmpty else { return nil }
        var score: Int
        if core == kw { score = 100 }
        else if core.hasPrefix(kw) || kw.hasPrefix(core) { score = 55 }
        else if core.contains(kw) { score = 40 }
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

// END DanmakuTitleMatch

/// Saved manual matches: series key → anime id (per source), so the next episodes match by position in that anime.
enum DanmakuMatches {
    private static func file(_ src: DanmakuSource) -> URL {
        URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support/Aroha/\(src.matchesFileName)")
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

@MainActor @Observable
final class ArohaDanmaku {
    static let shared = ArohaDanmaku()

    enum Status: Equatable {
        case idle, loading, loaded(count: Int, title: String), notMatched(query: String), failed(String), off
    }

    // Settings (AnimacX's set): opacity, size, area, speed, density, offset.
    var enabled: Bool = UserDefaults.standard.object(forKey: "aroha.dm.on") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "aroha.dm.on") }
    }
    var opacity: Double = UserDefaults.standard.object(forKey: "aroha.dm.opacity") as? Double ?? 0.85 {
        didSet { UserDefaults.standard.set(opacity, forKey: "aroha.dm.opacity") }
    }
    var scale: Double = UserDefaults.standard.object(forKey: "aroha.dm.scale") as? Double ?? 1.0 {
        didSet { UserDefaults.standard.set(scale, forKey: "aroha.dm.scale") }
    }
    /// Share of the picture's height the comments may use, from the top.
    var area: Double = UserDefaults.standard.object(forKey: "aroha.dm.area") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(area, forKey: "aroha.dm.area") }
    }
    /// Seconds a scrolling comment takes to cross the picture.
    var duration: Double = UserDefaults.standard.object(forKey: "aroha.dm.duration") as? Double ?? 8 {
        didSet { UserDefaults.standard.set(duration, forKey: "aroha.dm.duration") }
    }
    /// Share of the comments shown (0.1 … 1).
    var density: Double = UserDefaults.standard.object(forKey: "aroha.dm.density") as? Double ?? 1.0 {
        didSet { UserDefaults.standard.set(density, forKey: "aroha.dm.density") }
    }
    /// Seconds added to every comment's time (positive: later).
    var offset: Double = 0
    /// Comment filters (persisted and shared with Modules config).
    var hideTop: Bool = UserDefaults.standard.bool(forKey: "aroha.dm.hideTop") {
        didSet { UserDefaults.standard.set(hideTop, forKey: "aroha.dm.hideTop") }
    }
    var hideBottom: Bool = UserDefaults.standard.bool(forKey: "aroha.dm.hideBottom") {
        didSet { UserDefaults.standard.set(hideBottom, forKey: "aroha.dm.hideBottom") }
    }
    var hideColored: Bool = UserDefaults.standard.bool(forKey: "aroha.dm.hideColored") {
        didSet { UserDefaults.standard.set(hideColored, forKey: "aroha.dm.hideColored") }
    }

    func isFiltered(_ c: DanmakuComment) -> Bool {
        let defaults = UserDefaults.standard
        let top = defaults.object(forKey: "aroha.dm.hideTop") as? Bool ?? hideTop
        let bottom = defaults.object(forKey: "aroha.dm.hideBottom") as? Bool ?? hideBottom
        let colored = defaults.object(forKey: "aroha.dm.hideColored") as? Bool ?? hideColored
        if top && c.mode == 5 { return true }
        if bottom && c.mode == 4 { return true }
        if colored && (c.color & 0xFFFFFF) != 0xFFFFFF { return true }
        return false
    }

    var status: Status = .idle
    /// What is shown: `original`, or its simplified-Chinese conversion while that module is on.
    private(set) var comments: [DanmakuComment] = []
    private var original: [DanmakuComment] = []
    var target: DanmakuTarget?
    var panelOpen = false
    /// The panel over the video (from the banner, when the controls may be hidden).
    var inlinePanel = false
    /// The not-matched banner over the video, until dismissed or a match.
    var bannerShown = false
    /// Bumped by every load, so a late answer of an earlier one is dropped.
    private var generation = 0
    /// The source the current item's comments came from (ids are per source).
    private var source: DanmakuSource = .preferred()

    // Manual search.
    var searchText = ""
    var searching = false
    var results: [DanmakuRelay.Anime] = []
    var searchError: String?

    /// Called as the player's item changes.
    func play(_ t: DanmakuTarget?) {
        guard t != target else { return }
        target = t
        setComments([])
        offset = 0
        results = []
        searchError = nil
        bannerShown = false
        guard let t else { status = .idle; return }
        searchText = t.series
        load(t)
    }

    func stop() {
        generation += 1
        target = nil
        setComments([])
        status = .idle
        bannerShown = false
        panelOpen = false
        inlinePanel = false
    }

    private func load(_ t: DanmakuTarget) {
        generation += 1
        let gen = generation
        status = .loading
        Task { @MainActor in
            let preferred = DanmakuSource.preferred()
            do {
                do {
                    try await load(t, from: preferred, gen: gen)
                } catch let e as DanmakuRelay.Failure where preferred != .dandanMirror && e.relayUnusable {
                    // A self-hosted relay that is down or misconfigured: fall back to the built-in mirror.
                    guard gen == generation else { return }
                    try await load(t, from: .dandanMirror, gen: gen)
                }
            } catch {
                guard gen == generation else { return }
                status = .failed(error.localizedDescription)
                bannerShown = enabled
            }
        }
    }

    private func load(_ t: DanmakuTarget, from src: DanmakuSource, gen: Int) async throws {
        var found: (Int, String)?
        if let anime = DanmakuMatches.load(src)[t.key], let ep = t.episode ?? (t.movie ? 1 : nil) {
            let eps = try await DanmakuRelay.episodes(anime: anime, src)
            if ep - 1 < eps.count, ep >= 1 { found = (eps[ep - 1].id, eps[ep - 1].title) }
        }
        if found == nil { found = try await DanmakuRelay.match(t, src) }
        guard gen == generation else { return }
        source = src
        guard let (id, title) = found else {
            status = .notMatched(query: t.query)
            bannerShown = enabled
            return
        }
        try await fetch(id, title: title, gen: gen)
    }

    private func fetch(_ id: Int, title: String, gen: Int) async throws {
        let list = try await DanmakuRelay.comments(id, source)
        guard gen == generation else { return }
        setComments(list)
        status = .loaded(count: list.count, title: title.replacingOccurrences(of: "from dandan", with: "").trimmingCharacters(in: .whitespaces))
        bannerShown = false
        inlinePanel = false
        ArohaDanmakuLayer.reset()
    }

    func runSearch() {
        let q = searchText.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        searching = true
        searchError = nil
        let episode = target?.episode
        Task { @MainActor in
            defer { searching = false }
            do {
                results = try await DanmakuRelay.search(q, episode: nil, source)
                if results.isEmpty { searchError = "没有找到「\(q)」，换个名字试试（中文名、日文名或罗马音）" }
                _ = episode
            } catch {
                searchError = error.localizedDescription
            }
        }
    }

    /// The user picked an episode of a search result: load it, and remember the anime for this series.
    func choose(anime: DanmakuRelay.Anime, episode: DanmakuRelay.Episode) {
        if let key = target?.key { DanmakuMatches.save(key, anime: anime.id, source) }
        generation += 1
        let gen = generation
        status = .loading
        Task { @MainActor in
            do { try await fetch(episode.id, title: "\(anime.title) · \(episode.title)", gen: gen) } catch {
                if gen == generation { status = .failed(error.localizedDescription) }
            }
        }
    }

    private func setComments(_ list: [DanmakuComment]) {
        original = list
        comments = ArohaModule.danmakuSimplified.isOn ? Self.simplified(list) : list
    }

    /// The 弹幕繁转简 module switched: convert (or restore) what is loaded, and redraw what is on screen.
    func refreshConversion() {
        guard !original.isEmpty else { return }
        setComments(original)
        ArohaDanmakuLayer.reset()
    }

    private static let toSimplified = StringTransform("Hant-Hans")

    /// ICU's Traditional → Simplified transform (about 3 µs a comment).
    static func simplified(_ list: [DanmakuComment]) -> [DanmakuComment] {
        list.map { c in
            guard let s = c.text.applyingTransform(toSimplified, reverse: false), s != c.text else { return c }
            return DanmakuComment(id: c.id, time: c.time, mode: c.mode, color: c.color, text: s)
        }
    }

    var statusLine: String {
        switch status {
        case .idle: return "未开始"
        case .off: return "已关闭"
        case .loading: return "正在匹配弹幕…"
        case .loaded(let n, let title): return "\(n) 条 · \(title)"
        case .notMatched(let q): return "没有自动匹配到「\(q)」"
        case .failed(let m): return m
        }
    }
}

// MARK: Overlay

/// Draws the comments over the picture with Core Animation, following the playback clock (`ArohaPlayback.clock`).
struct ArohaDanmakuLayer: NSViewRepresentable {
    static let resetNotification = Notification.Name("aroha.danmaku.reset")
    @MainActor static func reset() { NotificationCenter.default.post(name: resetNotification, object: nil) }

    func makeNSView(context: Context) -> DanmakuView { DanmakuView() }
    func updateNSView(_ view: DanmakuView, context: Context) {}
}

@MainActor
final class DanmakuView: NSView {
    private struct Live { let layer: CATextLayer; let comment: DanmakuComment; let width: CGFloat; let lane: Int }

    private var link: CADisplayLink?
    private var live: [Live] = []
    private var cursor = 0
    private var lastPosition = -1.0
    private var scrollFree: [Double] = []
    private var topFree: [Double] = []
    private var bottomFree: [Double] = []
    private var lastSize = CGSize.zero
    private var lastComments = 0
    private var observer: NSObjectProtocol?
    private var pool: [CATextLayer] = []

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        observer = NotificationCenter.default.addObserver(forName: ArohaDanmakuLayer.resetNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.clear() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let l = displayLink(target: self, selector: #selector(step))
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func clear() {
        for l in live { recycle(l.layer) }
        live = []
        cursor = 0
        lastPosition = -1
        scrollFree = []
        topFree = []
        bottomFree = []
    }

    private func recycle(_ layer: CATextLayer) {
        layer.isHidden = true
        if pool.count < 300 { pool.append(layer) } else { layer.removeFromSuperlayer() }
    }

    private func makeLayer() -> CATextLayer {
        if let l = pool.popLast() { l.isHidden = false; return l }
        let l = CATextLayer()
        l.contentsScale = window?.backingScaleFactor ?? 2
        l.shadowColor = NSColor.black.cgColor
        l.shadowOpacity = 0.9
        l.shadowRadius = 1.2
        l.shadowOffset = .zero
        l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull(), "opacity": NSNull()]
        layer?.addSublayer(l)
        return l
    }

    @objc private func step() {
        let dm = ArohaDanmaku.shared
        let size = bounds.size
        guard dm.enabled, !dm.comments.isEmpty, size.width > 10, ArohaPlayback.shared.clock().live else {
            if !live.isEmpty { clear() }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let clock = ArohaPlayback.shared.clock()
        let now = clock.position - dm.offset
        let fontSize = max(14, min(36, size.height / 32 * dm.scale))
        let lineH = fontSize * 1.3
        let lanes = max(1, Int(size.height * dm.area / lineH))
        if size != lastSize || dm.comments.count != lastComments || abs(now - lastPosition) > 1.5 || lanes != scrollFree.count {
            // Resized, new list or a seek: start over from here.
            clear()
            lastSize = size
            lastComments = dm.comments.count
            scrollFree = Array(repeating: -1e9, count: lanes)
            topFree = Array(repeating: -1e9, count: lanes)
            bottomFree = Array(repeating: -1e9, count: max(1, lanes / 2))
            cursor = dm.comments.firstIndex { $0.time >= now - 0.2 } ?? dm.comments.count
        }
        lastPosition = now
        let duration = dm.duration
        let speed = (size.width + 200) / duration
        layer?.opacity = Float(dm.opacity)

        // Spawn what is due.
        let comments = dm.comments
        while cursor < comments.count, comments[cursor].time <= now {
            let c = comments[cursor]
            cursor += 1
            if now - c.time > 1 { continue }
            if dm.isFiltered(c) { continue }
            if dm.density < 0.999, Double(abs(c.id &* 2654435761) % 1000) / 1000 >= dm.density { continue }
            spawn(c, now: now, fontSize: fontSize, lineH: lineH, speed: speed, size: size)
        }

        // Move or retire.
        var keep: [Live] = []
        keep.reserveCapacity(live.count)
        for l in live {
            if dm.isFiltered(l.comment) { recycle(l.layer); continue }
            let age = now - l.comment.time
            switch l.comment.mode {
            case 4, 5:
                if age > 4 || age < -0.5 { recycle(l.layer); continue }
            default:
                let x = size.width - CGFloat(age) * speed
                if x + l.width < 0 || age < -0.5 { recycle(l.layer); continue }
                l.layer.position = CGPoint(x: x + l.width / 2, y: l.layer.position.y)
            }
            keep.append(l)
        }
        live = keep
    }

    private func spawn(_ c: DanmakuComment, now: Double, fontSize: CGFloat, lineH: CGFloat, speed: CGFloat, size: CGSize) {
        let font = NSFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attr = NSAttributedString(string: c.text, attributes: [
            .font: font,
            .foregroundColor: NSColor(red: CGFloat((c.color >> 16) & 0xFF) / 255, green: CGFloat((c.color >> 8) & 0xFF) / 255,
                                      blue: CGFloat(c.color & 0xFF) / 255, alpha: 1),
        ])
        let width = ceil(attr.size().width) + 4
        let y: CGFloat
        let lane: Int
        // Fixed comments sit in the middle of a row: one goes only where no scrolling comment of that row is still to
        // cross the middle, and holds the row from new scrolling ones while it shows.
        func scrollRow(_ y: CGFloat) -> Int? {
            let j = Int((size.height - 4 - y) / lineH)
            return scrollFree.indices.contains(j) ? j : nil
        }
        func rowClear(_ j: Int?) -> Bool {
            guard let j else { return true }
            let mid = size.width / 2 - width / 2
            return !live.contains { $0.lane == j && $0.comment.mode != 4 && $0.comment.mode != 5
                && size.width - CGFloat(now - $0.comment.time) * speed + $0.width > mid }
        }
        switch c.mode {
        case 5:
            guard let i = topFree.indices.first(where: { i in
                topFree[i] <= c.time && rowClear(scrollRow(size.height - (CGFloat(i) + 0.5) * lineH - 4))
            }) else { return }
            topFree[i] = c.time + 4
            lane = i
            y = size.height - (CGFloat(i) + 0.5) * lineH - 4
            if let j = scrollRow(y) { scrollFree[j] = max(scrollFree[j], c.time + 4) }
        case 4:
            guard let i = bottomFree.indices.first(where: { i in
                bottomFree[i] <= c.time && rowClear(scrollRow((CGFloat(i) + 0.5) * lineH + size.height * 0.2))
            }) else { return }
            bottomFree[i] = c.time + 4
            lane = -1 - i
            y = (CGFloat(i) + 0.5) * lineH + size.height * 0.2
            if let j = scrollRow(y) { scrollFree[j] = max(scrollFree[j], c.time + 4) }
        default:
            // A lane is free once the comment before has fully entered, with a gap.
            guard let i = scrollFree.indices.first(where: { scrollFree[$0] <= c.time }) else { return }
            scrollFree[i] = c.time + Double((width + fontSize) / speed)
            lane = i
            y = size.height - (CGFloat(i) + 0.5) * lineH - 4
        }
        let l = makeLayer()
        l.string = attr
        l.bounds = CGRect(x: 0, y: 0, width: width, height: lineH)
        let x: CGFloat = (c.mode == 4 || c.mode == 5) ? size.width / 2 : size.width - CGFloat(now - c.time) * speed + width / 2
        l.position = CGPoint(x: x, y: y)
        live.append(Live(layer: l, comment: c, width: width, lane: lane))
    }
}

// MARK: Controls

/// The control bar's danmaku button: on/off by click on its toggle, the panel for everything else.
struct ArohaDanmakuButton: View {
    let store: PlayerStore
    @State private var dm = ArohaDanmaku.shared

    var body: some View {
        PlayerIconButton(
            systemImage: dm.enabled ? "text.bubble.fill" : "text.bubble",
            label: "弹幕",
            id: "aroha.danmaku",
            selected: dm.panelOpen,
            badged: { if case .notMatched = dm.status { return true }; if case .failed = dm.status { return true }; return false }(),
            tooltip: "弹幕：\(dm.statusLine)"
        ) {
            dm.panelOpen.toggle()
        }
        .popover(isPresented: $dm.panelOpen, arrowEdge: .top) {
            ArohaDanmakuPanel()
                .playerPopover()
        }
        // The popover hangs from the control bar, which hides on its timer and would take the panel with it: while the
        // panel is open the bar stays, as a moving pointer keeps it.
        .task(id: dm.panelOpen) {
            while dm.panelOpen, !Task.isCancelled {
                _ = store.onInput(event: InputEventPointerMove.shared)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// Settings and the list, AnimacX's set: opacity, size, area, speed, density, offset; manual search when nothing matched.
struct ArohaDanmakuPanel: View {
    @State private var dm = ArohaDanmaku.shared
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Toggle("显示弹幕", isOn: $dm.enabled)
                    .toggleStyle(.switch)
                    .font(.system(size: 13.5, weight: .semibold))
                    .fixedSize()
                Spacer(minLength: 8)
                Picker("", selection: $tab) {
                    Text("设置").tag(0)
                    Text("匹配").tag(1)
                    Text("列表").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 174)
                .labelsHidden()
            }
            Text(dm.statusLine)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(Color.white.opacity(0.10))
            switch tab {
            case 0: settings
            case 1: search.frame(height: 300)
            default: list.frame(height: 300)
            }
        }
        .padding(16)
        .frame(width: 392, alignment: .topLeading)
        .onAppear {
            dm.hideTop = UserDefaults.standard.bool(forKey: "aroha.dm.hideTop")
            dm.hideBottom = UserDefaults.standard.bool(forKey: "aroha.dm.hideBottom")
            dm.hideColored = UserDefaults.standard.bool(forKey: "aroha.dm.hideColored")
            switch dm.status {
            case .notMatched, .failed: tab = 1
            default: break
            }
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            slider("透明度", value: $dm.opacity, in: 0.2...1, format: { "\(Int($0 * 100))%" })
            slider("字号", value: $dm.scale, in: 0.6...1.8, format: { String(format: "%.1f×", $0) })
            slider("显示区域", value: $dm.area, in: 0.25...1, step: 0.25, format: { $0 >= 1 ? "全屏" : "上方 \(Int($0 * 100))%" })
            slider("速度", value: Binding(get: { 16 - dm.duration }, set: { dm.duration = 16 - $0 }), in: 2...12,
                   format: { String(format: "%.0f 秒", 16 - $0) })
            slider("密度", value: $dm.density, in: 0.1...1, format: { "\(Int($0 * 100))%" })

            HStack(spacing: 8) {
                Text("时间偏移")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 60, alignment: .leading)
                Stepper(value: $dm.offset, in: -60...60, step: 0.5) {
                    Text(String(format: "%+.1f 秒", dm.offset))
                        .font(.system(size: 12).monospacedDigit())
                        .fixedSize()
                }
                Spacer()
                Button("归零") { dm.offset = 0 }
                    .font(.system(size: 11.5))
                    .disabled(dm.offset == 0)
            }

            Divider().overlay(Color.white.opacity(0.10))

            HStack(alignment: .center, spacing: 8) {
                Text("屏蔽过滤")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 60, alignment: .leading)
                HStack(spacing: 12) {
                    Toggle("隐藏顶部", isOn: $dm.hideTop)
                    Toggle("隐藏底部", isOn: $dm.hideBottom)
                    Toggle("隐藏彩色", isOn: $dm.hideColored)
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .fixedSize()
                Spacer(minLength: 0)
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                        format: @escaping (Double) -> String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.84))
                .frame(width: 60, alignment: .leading)
            if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
            Text(format(value.wrappedValue))
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 64, alignment: .trailing)
                .foregroundStyle(.white.opacity(0.68))
        }
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .notMatched = dm.status {
                Text("自动匹配没找到这部番。在下面搜索番名，选中对应的集即可；这部剧之后的集会自动沿用。")
                    .font(.callout)
            }
            HStack {
                TextField("番名（中文、日文或罗马音）", text: $dm.searchText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { dm.runSearch() }
                    .accessibilityIdentifier("aroha.danmaku.search")
                Button("搜索") { dm.runSearch() }.keyboardShortcut(.defaultAction).disabled(dm.searching)
            }
            if dm.searching { ProgressView().controlSize(.small) }
            if let e = dm.searchError { Text(e).font(.callout).foregroundStyle(.orange) }
            List {
                ForEach(dm.results) { anime in
                    DisclosureGroup(anime.title.replacingOccurrences(of: "from dandan", with: "")) {
                        ForEach(anime.episodes) { ep in
                            Button(ep.title) { dm.choose(anime: anime, episode: ep); }
                                .buttonStyle(.link)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
        List(dm.comments) { c in
            Button {
                ArohaPlayback.shared.seek(to: max(0, c.time + dm.offset - 1))
            } label: {
                HStack(alignment: .firstTextBaseline) {
                    Text(String(format: "%02d:%02d", Int(c.time) / 60, Int(c.time) % 60))
                        .monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
                    Text(c.text).lineLimit(1)
                }
            }
            .buttonStyle(.plain)
        }
        .listStyle(.inset)
        // Opens at what is playing now, not at the episode's first comment.
        .onAppear {
            let now = ArohaPlayback.shared.clock().position - dm.offset
            if let c = dm.comments.first(where: { $0.time >= now - 2 }) { proxy.scrollTo(c.id, anchor: .top) }
        }
        }
    }
}

/// Over the video when no danmaku matched: what happened and the way out (manual search), not a line of small text.
struct ArohaDanmakuBanner: View {
    @State private var dm = ArohaDanmaku.shared

    var body: some View {
        if dm.bannerShown {
            HStack(spacing: 12) {
                Image(systemName: "text.bubble").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text({ if case .failed = dm.status { return "弹幕加载失败" }; return "没有自动匹配到弹幕" }()).font(.headline)
                    Text({ if case .notMatched(let q) = dm.status { return "「\(q)」· 搜索番名后选中对应的集" }; return dm.statusLine }())
                        .font(.callout).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Button("手动搜索") {
                    dm.bannerShown = false
                    dm.inlinePanel = true
                }
                .buttonStyle(.borderedProminent)
                Button {
                    dm.bannerShown = false
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityIdentifier("aroha.danmaku.banner")
            .task {
                try? await Task.sleep(for: .seconds(12))
                dm.bannerShown = false
            }
        }
    }
}
#endif
