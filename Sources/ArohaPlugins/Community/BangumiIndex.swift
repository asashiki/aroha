import Foundation
import Observation
import ArohaCore

/// The anime series of all signed-in libraries, fetched per library (anime libraries by name — 番, 漫, 动画, Anime —
/// else every TV library) and cached on disk (`emby_anime_index.json`), tracking which `serverIds` were indexed so
/// adding or changing a server immediately re-indexes across all servers.
/// Disk decoding, index construction, and per-subject matches are cached/backgrounded so 追番 opens instantaneously.
@MainActor @Observable
final class BangumiLibraryIndex {
    static let shared = BangumiLibraryIndex()

    struct Entry: Codable, Hashable, Sendable { let id: String; let name: String; let original: String?; let year: Int?; var serverId: String? }
    private struct Stored: Codable, Sendable { let date: Date; let entries: [Entry]; let serverIds: [String]? }

    private(set) var entries: [Entry] = []
    private(set) var loading = false
    private(set) var failed = false
    @ObservationIgnored private var keys: [String: [Entry]] = [:]
    @ObservationIgnored private var indexedServerIds: Set<String> = []
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var indexGeneration = 0
    @ObservationIgnored private var matchCache: [Int: [Hit]] = [:]
    @ObservationIgnored private var matchCacheSignature = ""

    private static let file = "emby_anime_index.json"

    // Precompiled season regexes (avoid recompiling 4 regexes per title on the main thread).
    private struct SeasonPattern: @unchecked Sendable {
        let regex: NSRegularExpression
        let extract: @Sendable (String) -> Int?
    }

    private nonisolated static let seasonPatterns: [SeasonPattern] = {
        let cn: [String: Int] = ["一": 1, "二": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        let roman: [String: Int] = ["Ⅱ": 2, "Ⅲ": 3, "Ⅳ": 4, "Ⅴ": 5, "Ⅵ": 6]
        let defs: [(String, @Sendable (String) -> Int?)] = [
            (#"第([一二三四五六七八九十]|\d+)(季|期|部)"#, { Int($0) ?? cn[$0] }),
            (#"(?i)season\s*(\d+)"#, { Int($0) }),
            (#"(?i)(\d+)(?:st|nd|rd|th)\s*season"#, { Int($0) }),
            (#"(Ⅱ|Ⅲ|Ⅳ|Ⅴ|Ⅵ)"#, { roman[$0] }),
        ]
        return defs.compactMap { pattern, fn in
            guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
            return SeasonPattern(regex: re, extract: fn)
        }
    }()

    private init() {}

    func loadFromDisk() {
        guard !loaded else { return }
        loaded = true
        if let s = CommunityFiles.read(Stored.self, Self.file) {
            indexedServerIds = Set(s.serverIds ?? s.entries.compactMap(\.serverId))
            apply(entries: s.entries, builtKeys: Self.buildKeys(s.entries))
        }
    }

    /// Loads `emby_anime_index.json` and builds the normalized lookup table off `@MainActor`.
    func loadFromDiskAsync() async {
        guard !loaded else { return }
        let file = Self.file
        let result = await Task.detached(priority: .userInitiated) { () -> (entries: [Entry], serverIds: Set<String>, keys: [String: [Entry]])? in
            guard let s = CommunityFiles.read(Stored.self, file) else { return nil }
            let sids = Set(s.serverIds ?? s.entries.compactMap(\.serverId))
            let built = Self.buildKeys(s.entries)
            return (s.entries, sids, built)
        }.value
        guard !loaded else { return }
        loaded = true
        if let result {
            indexedServerIds = result.serverIds
            apply(entries: result.entries, builtKeys: result.keys)
        }
    }

    private var age: TimeInterval {
        ((try? FileManager.default.attributesOfItem(atPath: CommunityFiles.url(Self.file).path)[.modificationDate]) as? Date)
            .map { -$0.timeIntervalSinceNow } ?? .infinity
    }

    /// Re-indexes immediately when servers were added/changed, or when the stored index is older than 12 hours / forced.
    func refresh(force: Bool = false) async {
        await loadFromDiskAsync()
        let clients = ServerManager.shared.allClients
        guard !clients.isEmpty else {
            if !entries.isEmpty || !indexedServerIds.isEmpty {
                indexedServerIds = []
                apply(entries: [], builtKeys: [:])
            }
            return
        }
        let currentServerIds = Set(clients.map(\.account.id))
        let serversChanged = currentServerIds != indexedServerIds
        guard !loading, force || entries.isEmpty || serversChanged || age > 12 * 3600 else { return }
        loading = true
        failed = false
        defer { loading = false }
        var out: [Entry] = []
        var anyServer = false
        var succeededServerIds: Set<String> = []
        for client in clients {
            let serverId = client.account.id
            guard let libs = try? await client.libraries() else { continue }
            anyServer = true
            succeededServerIds.insert(serverId)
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
        guard anyServer else { failed = true; return }
        let finalOut = out
        let finalServerIds = succeededServerIds
        let builtKeys = await Task.detached(priority: .userInitiated) { Self.buildKeys(finalOut) }.value
        indexedServerIds = finalServerIds
        apply(entries: finalOut, builtKeys: builtKeys)
        let file = Self.file
        Task.detached(priority: .utility) {
            CommunityFiles.write(Stored(date: Date(), entries: finalOut, serverIds: Array(finalServerIds).sorted()), file)
        }
    }

    private func apply(entries list: [Entry], builtKeys: [String: [Entry]]) {
        entries = list
        keys = builtKeys
        indexGeneration &+= 1
        matchCache.removeAll(keepingCapacity: true)
        matchCacheSignature = ""
    }

    private nonisolated static func buildKeys(_ list: [Entry]) -> [String: [Entry]] {
        var k: [String: [Entry]] = [:]
        k.reserveCapacity(list.count * 2)
        for e in list {
            for n in [e.name, e.original].compactMap({ $0 }) where !n.isEmpty {
                for key in [Self.norm(n), Self.seasonless(n).key] where !key.isEmpty {
                    var bucket = k[key] ?? []
                    if !bucket.contains(where: { $0.id == e.id && $0.serverId == e.serverId }) {
                        bucket.append(e)
                        k[key] = bucket
                    }
                }
            }
        }
        return k
    }

    /// The server a series id belongs to (v1 entries have none: the first server).
    func serverId(of seriesId: String) -> String? {
        entries.first { $0.id == seriesId }?.serverId ?? ServerManager.shared.accounts.first?.id
    }

    /// A name with its season mark taken out wherever it sits (「无职转生 第三季 ～…～」, "無職転生Ⅲ ～…～"), normalised,
    /// and the season the mark said.
    nonisolated static func seasonless(_ s: String) -> (key: String, season: Int?) {
        var t = s
        var season: Int?
        for p in seasonPatterns {
            guard let m = p.regex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)),
                  let r = Range(m.range(at: 1), in: t), let whole = Range(m.range, in: t) else { continue }
            season = season ?? p.extract(String(t[r]))
            t.removeSubrange(whole)
        }
        return (norm(t), season)
    }

    /// Letters and digits only, lower-cased, full-width folded: 「幼女战记！」and "幼女战记" are one name.
    nonisolated static func norm(_ s: String) -> String {
        let folded = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        return String(folded.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    struct Hit: Hashable, Sendable { var serverId: String; var series: String; var season: Int }

    /// All servers that hold a copy of this Bangumi subject, ordered by `ServerManager.shared.accounts`.
    /// Memoized per `(indexGeneration, accountOrder, mapGeneration)` so SwiftUI grid renders in O(1).
    func matches(_ s: BangumiSubject) -> [Hit] {
        let bgm = BangumiStore.shared
        let accounts = ServerManager.shared.accounts
        let sig = "\(indexGeneration)|\(bgm.mapGeneration)|\(accounts.map(\.id).joined(separator: ","))"
        if sig != matchCacheSignature {
            matchCache.removeAll(keepingCapacity: true)
            matchCacheSignature = sig
        }
        if let cached = matchCache[s.id] { return cached }

        let order = Dictionary(uniqueKeysWithValues: accounts.enumerated().map { ($0.element.id, $0.offset) })
        let fallbackServer = accounts.first?.id
        var byServer: [String: Hit] = [:]

        func add(_ entry: Entry, season: Int) {
            guard let sid = entry.serverId ?? fallbackServer, order[sid] != nil else { return }
            if byServer[sid] == nil {
                byServer[sid] = Hit(serverId: sid, series: entry.id, season: season)
            }
        }

        // 1. Saved matches (in-memory cached map; no synchronous disk I/O).
        let savedMap = bgm.loadMap()
        for (key, subjectId) in savedMap where subjectId == s.id {
            let parts = key.split(separator: "#")
            let seriesId = String(parts[0])
            let season = parts.count > 1 ? Int(parts[1]) ?? 1 : 1
            let matchedEntries = entries.filter { $0.id == seriesId }
            if !matchedEntries.isEmpty {
                for e in matchedEntries { add(e, season: season) }
            } else if let sid = serverId(of: seriesId), order[sid] != nil, byServer[sid] == nil {
                byServer[sid] = Hit(serverId: sid, series: seriesId, season: season)
            }
        }

        var mapDirty = false
        var updatedMap = savedMap
        func remember(_ id: String, _ season: Int) {
            let k = "\(id)#\(season)"
            if updatedMap[k] == nil {
                updatedMap[k] = s.id
                mapDirty = true
            }
        }

        // 2. Exact normalised title or split-season base title.
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (base, season) = BangumiAPI.splitSeason(title)
            for name in [title, base] {
                if let bucket = keys[Self.norm(name)] {
                    for e in bucket {
                        remember(e.id, season)
                        add(e, season: season)
                    }
                }
            }
        }

        // 3. Seasonless title match.
        for title in [s.nameCN, s.name] where !title.isEmpty {
            let (key, season) = Self.seasonless(title)
            if !key.isEmpty, let bucket = keys[key] {
                let n = season ?? 1
                for e in bucket {
                    remember(e.id, n)
                    add(e, season: n)
                }
            }
        }

        // 4. Prefix match for long-subtitled later seasons (only for servers not yet matched).
        if byServer.count < accounts.count {
            var bestByServer: [String: (keyLen: Int, entry: Entry)] = [:]
            for title in [s.nameCN, s.name] where !title.isEmpty {
                let n = Self.norm(title)
                for (key, bucket) in keys where key.count >= 3 && key.count < n.count && n.hasPrefix(key) {
                    for e in bucket {
                        guard let sid = e.serverId ?? fallbackServer, order[sid] != nil, byServer[sid] == nil else { continue }
                        if key.count > (bestByServer[sid]?.keyLen ?? 0) {
                            bestByServer[sid] = (key.count, e)
                        }
                    }
                }
            }
            if !bestByServer.isEmpty {
                let season = BangumiAPI.splitSeason(s.nameCN.isEmpty ? s.name : s.nameCN).1
                for (_, pair) in bestByServer {
                    add(pair.entry, season: season > 1 ? season : 0)
                }
            }
        }

        let sorted = byServer.values.sorted { (order[$0.serverId] ?? .max) < (order[$1.serverId] ?? .max) }
        if mapDirty {
            bgm.saveMap(updatedMap)
            // Keep our freshly computed entry valid under the bumped mapGeneration.
            matchCacheSignature = "\(indexGeneration)|\(bgm.mapGeneration)|\(accounts.map(\.id).joined(separator: ","))"
        }
        matchCache[s.id] = sorted
        return sorted
    }

    /// Preferred match (first server in user's server order).
    func match(_ s: BangumiSubject) -> Hit? {
        matches(s).first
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
    /// The series (and season) an item belongs to; `season` overrides the item's own (the detail popover's picker).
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
