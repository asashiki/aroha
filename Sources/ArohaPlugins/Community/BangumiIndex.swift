import Foundation
import Observation
import ArohaCore

/// The anime series of the libraries (v1 `ArohaEmbyIndex`), fetched in one go per library (the anime libraries by name —
/// 番, 漫, 动画 — else every TV library) and kept on disk (`emby_anime_index.json`, v1 format plus the server id), so a
/// Bangumi title finds its series here instead of in a search per title. Works through `ServerManager` clients, so
/// Emby, Jellyfin and Plex all count.
@MainActor @Observable
final class BangumiLibraryIndex {
    static let shared = BangumiLibraryIndex()

    struct Entry: Codable, Hashable { let id: String; let name: String; let original: String?; let year: Int?; var serverId: String? }
    private struct Stored: Codable { let date: Date; let entries: [Entry] }

    private(set) var entries: [Entry] = []
    private(set) var loading = false
    private(set) var failed = false
    @ObservationIgnored private var keys: [String: String] = [:]
    @ObservationIgnored private var loaded = false

    private static let file = "emby_anime_index.json"

    private init() {}

    func loadFromDisk() {
        guard !loaded else { return }
        loaded = true
        if let s = CommunityFiles.read(Stored.self, Self.file) { use(s.entries) }
    }

    private var age: TimeInterval {
        ((try? FileManager.default.attributesOfItem(atPath: CommunityFiles.url(Self.file).path)[.modificationDate]) as? Date)
            .map { -$0.timeIntervalSinceNow } ?? .infinity
    }

    /// A fresh index when the stored one is older than half a day (or `force`).
    func refresh(force: Bool = false) async {
        loadFromDisk()
        let clients = ServerManager.shared.allClients
        guard !loading, force || entries.isEmpty || age > 12 * 3600, !clients.isEmpty else { return }
        loading = true
        failed = false
        defer { loading = false }
        var out: [Entry] = []
        var anyServer = false
        for client in clients {
            let serverId = client.account.id
            guard let libs = try? await client.libraries() else { continue }
            anyServer = true
            let anime = libs.filter { l in ["番", "漫", "动画", "Anime", "anime"].contains { l.name.contains($0) } }
            let pick = anime.isEmpty ? libs.filter { $0.collectionType == "tvshows" } : anime
            for lib in pick {
                var start = 0
                while true {
                    var q = ItemQuery(parentId: lib.itemId, kinds: [.series], recursive: true, sort: .title, start: start, limit: 500)
                    q.recursive = true
                    guard let page = try? await client.items(q) else { break }
                    out += page.items.map { Entry(id: $0.ref.itemId, name: $0.title, original: $0.originalTitle, year: $0.year, serverId: serverId) }
                    start += page.items.count
                    if page.items.isEmpty || start >= page.total { break }
                }
            }
        }
        guard anyServer, !out.isEmpty else { failed = true; return }
        use(out)
        CommunityFiles.write(Stored(date: Date(), entries: out), Self.file)
    }

    private func use(_ list: [Entry]) {
        entries = list
        var k: [String: String] = [:]
        for e in list {
            for n in [e.name, e.original].compactMap({ $0 }) where !n.isEmpty {
                for key in [Self.norm(n), Self.seasonless(n).key] where !key.isEmpty {
                    if k[key] == nil { k[key] = e.id }
                }
            }
        }
        keys = k
    }

    /// The server a series id belongs to (v1 entries have none: the first server).
    func serverId(of seriesId: String) -> String? {
        entries.first { $0.id == seriesId }?.serverId ?? ServerManager.shared.accounts.first?.id
    }

    /// A name with its season mark taken out wherever it sits (「无职转生 第三季 ～…～」, "無職転生Ⅲ ～…～"), normalised,
    /// and the season the mark said.
    static func seasonless(_ s: String) -> (key: String, season: Int?) {
        let cn = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        let roman = ["Ⅱ": 2, "Ⅲ": 3, "Ⅳ": 4, "Ⅴ": 5, "Ⅵ": 6]
        var t = s
        var season: Int?
        let patterns: [(String, (String) -> Int?)] = [
            (#"第([一二三四五六七八九十]|\d+)(季|期|部)"#, { Int($0) ?? cn[$0] }),
            (#"(?i)season\s*(\d+)"#, { Int($0) }),
            (#"(?i)(\d+)(?:st|nd|rd|th)\s*season"#, { Int($0) }),
            (#"(Ⅱ|Ⅲ|Ⅳ|Ⅴ|Ⅵ)"#, { roman[$0] }),
        ]
        for (p, f) in patterns {
            guard let re = try? NSRegularExpression(pattern: p),
                  let m = re.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t), let whole = Range(m.range, in: t) else { continue }
            season = season ?? f(String(t[r]))
            t.removeSubrange(whole)
        }
        return (norm(t), season)
    }

    /// Letters and digits only, lower-cased, full-width folded: 「幼女战记！」and "幼女战记" are one name.
    static func norm(_ s: String) -> String {
        let folded = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return String(folded.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    struct Hit: Hashable { var serverId: String; var series: String; var season: Int }

    /// The series a Bangumi subject is, and its season: the saved match, else its Chinese or Japanese name (with any
    /// season mark taken off) against the series' names and original titles. Season 0 = not known yet.
    func match(_ s: BangumiSubject) -> Hit? {
        let bgm = BangumiStore.shared
        func hit(_ id: String, _ season: Int) -> Hit? {
            guard let server = serverId(of: id) else { return nil }
            return Hit(serverId: server, series: id, season: season)
        }
        if let key = bgm.loadMap().first(where: { $0.value == s.id })?.key {
            let parts = key.split(separator: "#")
            return hit(String(parts[0]), parts.count > 1 ? Int(parts[1]) ?? 1 : 1)
        }
        func remember(_ id: String, _ season: Int) {
            var m = bgm.loadMap()
            m["\(id)#\(season)"] = m["\(id)#\(season)"] ?? s.id
            bgm.saveMap(m)
        }
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (base, season) = BangumiAPI.splitSeason(title)
            for name in [title, base] {
                if let id = keys[Self.norm(name)] {
                    remember(id, season)
                    return hit(id, season)
                }
            }
        }
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (key, season) = Self.seasonless(title)
            if !key.isEmpty, let id = keys[key] {
                let n = season ?? 1
                remember(id, n)
                return hit(id, n)
            }
        }
        // A later season under its own long title (无职转生Ⅲ ～…～, 某某 第三季 副标题): the longest series name it starts
        // with; the season then by air date when opened (season 0 = not known yet).
        var best: (key: String, id: String)?
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let n = Self.norm(title)
            for (key, id) in keys where key.count >= 3 && key.count < n.count && n.hasPrefix(key) {
                if key.count > (best?.key.count ?? 0) { best = (key, id) }
            }
        }
        if let best {
            let season = BangumiAPI.splitSeason(s.nameCN.isEmpty ? s.name : s.nameCN).1
            return hit(best.id, season > 1 ? season : 0)
        }
        return nil
    }

    /// The season (number and id) of a series to open for a subject: by number, else the one first aired nearest the
    /// subject's date (within ~a year), remembered in the map.
    func season(for hit: Hit, subject: BangumiSubject) async -> (number: Int, id: String)? {
        guard hit.season != 1, let client = ServerManager.shared.client(hit.serverId),
              let seasons = try? await client.seasons(seriesId: hit.series) else { return nil }
        if hit.season > 1, let s = seasons.first(where: { $0.index == hit.season }) { return (hit.season, s.ref.itemId) }
        guard let date = subject.date, let when = Self.day(date) else { return nil }
        var best: (Int, String, TimeInterval)?
        for s in seasons {
            guard let n = s.index, n > 0 else { continue }
            let start = s.premiereDate ?? s.year.flatMap { Self.day("\($0)-07-01") }
            guard let start else { continue }
            let gap = abs(start.timeIntervalSince(when))
            if gap < 400 * 86400, gap < (best?.2 ?? .infinity) { best = (n, s.ref.itemId, gap) }
        }
        guard let best else { return nil }
        var m = BangumiStore.shared.loadMap()
        m["\(hit.series)#\(best.0)"] = subject.id
        BangumiStore.shared.saveMap(m)
        return (best.0, best.1)
    }

    private static func day(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.date(from: String(s.prefix(10)))
    }
}

/// Builds `BangumiSeriesRef`s from library items (series / season / episode / movie), with the series' provider ids.
@MainActor
enum BangumiRefs {
    /// The series (and season) an item belongs to; `season` overrides the item's own (the detail page's picker).
    static func ref(for item: MediaItem, season: Int? = nil) async -> BangumiSeriesRef? {
        let serverId = item.ref.serverId
        let client = ServerManager.shared.client(serverId)
        switch item.kind {
        case .series:
            return BangumiSeriesRef(serverId: serverId, seriesId: item.ref.itemId, series: item.title, original: item.originalTitle,
                                    season: season ?? 1, year: item.year, bangumiId: bangumiId(item))
        case .season, .episode:
            guard let seriesId = item.seriesId else { return nil }
            let series = try? await client?.item(seriesId)
            let n = season ?? (item.kind == .season ? item.index : item.parentIndex) ?? 1
            return BangumiSeriesRef(serverId: serverId, seriesId: seriesId, series: series?.title ?? item.seriesTitle ?? item.title,
                                    original: series?.originalTitle, season: n, year: series?.year ?? item.year,
                                    bangumiId: series.flatMap(bangumiId))
        case .movie:
            // Movies only with the server's own Bangumi id (titles alone match too loosely).
            guard let b = bangumiId(item) else { return nil }
            return BangumiSeriesRef(serverId: serverId, seriesId: item.ref.itemId, series: item.title, original: item.originalTitle,
                                    season: 1, year: item.year, bangumiId: b)
        default:
            return nil
        }
    }

    static func bangumiId(_ item: MediaItem) -> String? {
        item.providerIds.first { $0.key.lowercased() == "bangumi" }?.value
    }
}
