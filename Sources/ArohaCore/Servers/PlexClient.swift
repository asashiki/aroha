import Foundation

/// Plex Media Server client. `account.url` is the chosen connection URI, the token is the server access token.
public actor PlexClient: MediaServerClient {
    public nonisolated let account: ServerAccount
    nonisolated let base: String
    nonisolated let token: String
    private var sectionCache: [Library]?
    /// Successful series lookups only, so a failed one is retried.
    private var seriesIdsCache: [String: [String: String]] = [:]

    /// Plex leaves the external ids (`Guid`) out unless asked.
    static let includeGuids: (String, String?) = ("includeGuids", "1")

    public init(account: ServerAccount, token: String) {
        self.account = account
        self.token = token
        var b = account.url
        while b.hasSuffix("/") { b.removeLast() }
        self.base = b
    }

    static func plexHeaders(token: String?) -> [String: String] {
        var h = [
            "Accept": "application/json",
            "X-Plex-Product": ArohaClientInfo.name,
            "X-Plex-Version": ArohaClientInfo.version,
            "X-Plex-Client-Identifier": ArohaClientInfo.deviceId,
            "X-Plex-Platform": ArohaClientInfo.platformName,
            "X-Plex-Platform-Version": ProcessInfo.processInfo.operatingSystemVersionString,
            "X-Plex-Device": ArohaClientInfo.deviceModel,
            "X-Plex-Device-Name": ArohaClientInfo.deviceName,
            "X-Plex-Language": Locale.preferredLanguages.first ?? "en",
        ]
        if let token { h["X-Plex-Token"] = token }
        return h
    }

    // MARK: - Transport

    nonisolated func url(_ path: String, _ query: [(String, String?)] = []) throws -> URL {
        guard var c = URLComponents(string: base + path) else { throw MediaServerError.badURL(base + path) }
        let existing = (c.queryItems ?? []).map { ($0.name, $0.value) }
        c.setQuery(existing + query)
        guard let u = c.url else { throw MediaServerError.badURL(base + path) }
        return u
    }

    func send(_ path: String, _ query: [(String, String?)] = [], method: String = "GET",
              headers: [String: String] = [:], once: Bool = false) async throws -> JSONValue {
        var r = URLRequest(url: try url(path, query))
        r.httpMethod = method
        for (k, v) in Self.plexHeaders(token: token).merging(headers, uniquingKeysWith: { _, b in b }) { r.setValue(v, forHTTPHeaderField: k) }
        let (data, _) = try await HTTPTransport.send(r, once: once)
        if data.isEmpty || data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) { return .null }
        return try JSONValue.parse(data)
    }

    func get(_ path: String, _ query: [(String, String?)] = []) async throws -> JSONValue { try await send(path, query) }

    /// `get` for every response that is mapped to items.
    func getItems(_ path: String, _ query: [(String, String?)] = []) async throws -> JSONValue {
        try await get(path, query + [Self.includeGuids])
    }

    func metadata(_ j: JSONValue) -> [MediaItem] {
        j["MediaContainer"]["Metadata"].array.map { PlexMapper.item($0, serverId: account.id) }
    }

    nonisolated func sectionKey(_ id: String?) -> String? {
        guard let id, id.hasPrefix(PlexMapper.sectionPrefix) else { return nil }
        return String(id.dropFirst(PlexMapper.sectionPrefix.count))
    }

    static func page(start: Int, size: Int) -> [(String, String?)] {
        [("X-Plex-Container-Start", String(start)), ("X-Plex-Container-Size", String(size))]
    }

    // MARK: - Browsing

    public func libraries() async throws -> [Library] {
        let j = try await get("/library/sections")
        let libs = j["MediaContainer"]["Directory"].array.map { PlexMapper.library($0, serverId: account.id) }
        sectionCache = libs
        return libs
    }

    func sections() async throws -> [Library] {
        if let sectionCache { return sectionCache }
        return try await libraries()
    }

    public func homeSections() async throws -> [HomeSection] {
        let libs = try await sections()
        async let deckJ = try? getItems("/library/onDeck", Self.page(start: 0, size: 24))
        async let continueJ = try? getItems("/hubs/continueWatching/items", Self.page(start: 0, size: 24))
        let latestLibs = libs.filter { ["movies", "tvshows", "music"].contains($0.collectionType ?? "") }
        let latest: [(Int, [MediaItem])] = await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for (i, lib) in latestLibs.enumerated() {
                guard let key = sectionKey(lib.itemId) else { continue }
                group.addTask {
                    let j = try? await self.getItems("/library/sections/\(key)/recentlyAdded", Self.page(start: 0, size: 24))
                    return (i, await self.metadata(j ?? .null))
                }
            }
            var out: [(Int, [MediaItem])] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }
        }
        var sections: [HomeSection] = []
        // Continue watching (in-progress) and on deck (next episodes).
        let cont = metadata(await continueJ ?? .null)
        let deck = metadata(await deckJ ?? .null)
        let inProgress = cont.isEmpty ? deck.filter { $0.user.position > 0 } : cont
        let upNext = deck.filter { $0.user.position <= 0 && $0.kind == .episode }
        if !inProgress.isEmpty {
            sections.append(HomeSection(id: "\(account.id)/resume", kind: .continueWatching, title: "继续观看", items: inProgress))
        }
        if !upNext.isEmpty {
            sections.append(HomeSection(id: "\(account.id)/nextup", kind: .nextUp, title: "接下来", items: upNext))
        }
        for (i, items) in latest where !items.isEmpty {
            let lib = latestLibs[i]
            sections.append(HomeSection(id: "\(account.id)/latest/\(lib.itemId)", kind: .latest, title: "最新 · \(lib.name)",
                                        items: items, libraryId: lib.itemId))
        }
        return sections
    }

    static func sortParam(_ s: SortField, ascending: Bool) -> String {
        let field = switch s {
        case .title: "titleSort"
        case .dateAdded: "addedAt"
        case .premiereDate: "originallyAvailableAt"
        case .communityRating: "audienceRating"
        case .runtime: "duration"
        case .random: "random"
        case .lastPlayed: "lastViewedAt"
        }
        return s == .random ? field : field + (ascending ? "" : ":desc")
    }

    nonisolated func filterQuery(_ q: ItemQuery) -> [(String, String?)] {
        var out: [(String, String?)] = [("sort", Self.sortParam(q.sort, ascending: q.ascending))]
        if let t = q.kinds.compactMap(PlexMapper.typeNumber).first { out.append(("type", String(t))) }
        if !q.genres.isEmpty { out.append(("genre", q.genres.joined(separator: ","))) }
        if !q.years.isEmpty { out.append(("year", q.years.map(String.init).joined(separator: ","))) }
        if let s = q.searchTerm, !s.isEmpty { out.append(("title", s)) }
        if q.unplayedOnly { out.append(("unwatched", "1")) }
        if q.favoritesOnly { out.append(("userRating>>", "9")) }
        return out
    }

    public func items(_ query: ItemQuery) async throws -> ItemPage {
        if let key = sectionKey(query.parentId) {
            // Genre filters on Plex take genre ids; resolve names first.
            var q = query
            var extra: [(String, String?)] = []
            if !query.genres.isEmpty {
                let dirs = (try? await get("/library/sections/\(key)/genre"))?["MediaContainer"]["Directory"].array ?? []
                let ids = query.genres.compactMap { g in dirs.first { $0["title"].string == g }?["key"].string }
                q.genres = []
                if !ids.isEmpty { extra.append(("genre", ids.joined(separator: ","))) }
            }
            let path = query.recursive || !query.kinds.isEmpty ? "/library/sections/\(key)/all" : "/library/sections/\(key)/folder"
            let j = try await getItems(path, filterQuery(q) + extra + Self.page(start: query.start, size: query.limit))
            let items = metadata(j)
            let c = j["MediaContainer"]
            return ItemPage(items: items, total: c["totalSize"].int ?? c["size"].int ?? items.count)
        }
        if let parent = query.parentId {
            // A collection / playlist / any container.
            let path = parent.hasPrefix("/") ? parent : "/library/metadata/\(parent)/children"
            let j = try await getItems(path, Self.page(start: query.start, size: query.limit))
            let items = metadata(j)
            let c = j["MediaContainer"]
            return ItemPage(items: items, total: c["totalSize"].int ?? c["size"].int ?? items.count)
        }
        if let term = query.searchTerm, !term.isEmpty {
            let all = try await search(term, limit: query.limit)
            let filtered = query.kinds.isEmpty ? all : all.filter { query.kinds.contains($0.kind) }
            return ItemPage(items: filtered, total: filtered.count)
        }
        // No parent: every matching library, merged.
        let wanted = Set(query.kinds)
        let libs = try await sections().filter { lib in
            switch lib.collectionType {
            case "movies": wanted.isEmpty || !wanted.isDisjoint(with: [.movie, .video, .collection])
            case "tvshows": wanted.isEmpty || !wanted.isDisjoint(with: [.series, .season, .episode, .collection])
            case "music": !wanted.isDisjoint(with: [.musicArtist, .musicAlbum, .track])
            default: false
            }
        }
        var merged: [MediaItem] = []
        var total = 0
        for lib in libs {
            var q = query
            q.parentId = lib.itemId
            q.start = 0
            q.limit = query.start + query.limit
            let page = try await items(q)
            merged += page.items
            total += page.total
        }
        merged = sortLocally(merged, query.sort, query.ascending)
        let slice = Array(merged.dropFirst(query.start).prefix(query.limit))
        return ItemPage(items: slice, total: total)
    }

    nonisolated func sortLocally(_ items: [MediaItem], _ sort: SortField, _ asc: Bool) -> [MediaItem] {
        let sorted: [MediaItem] = switch sort {
        case .title: items.sorted { ($0.sortTitle ?? $0.title).localizedStandardCompare($1.sortTitle ?? $1.title) == .orderedAscending }
        case .dateAdded: items.sorted { ($0.dateAdded ?? .distantPast) < ($1.dateAdded ?? .distantPast) }
        case .premiereDate: items.sorted { ($0.premiereDate ?? .distantPast) < ($1.premiereDate ?? .distantPast) }
        case .communityRating: items.sorted { ($0.communityRating ?? 0) < ($1.communityRating ?? 0) }
        case .runtime: items.sorted { ($0.runtime ?? 0) < ($1.runtime ?? 0) }
        case .lastPlayed: items.sorted { ($0.user.lastPlayed ?? .distantPast) < ($1.user.lastPlayed ?? .distantPast) }
        case .random: items.shuffled()
        }
        return asc || sort == .random ? sorted : sorted.reversed()
    }

    func itemJSON(_ id: String) async throws -> JSONValue {
        let j = try await get("/library/metadata/\(id)", [("includeMarkers", "1"), ("includeChapters", "1"),
                                                         Self.includeGuids, ("includeOnDeck", "1")])
        let m = j["MediaContainer"]["Metadata"][0]
        guard !m.isNull else { throw MediaServerError.http(404, "找不到") }
        return m
    }

    public func item(_ id: String) async throws -> MediaItem {
        PlexMapper.item(try await itemJSON(id), serverId: account.id)
    }

    public func children(of id: String) async throws -> [MediaItem] {
        if let key = sectionKey(id) { return try await items(ItemQuery(parentId: PlexMapper.sectionPrefix + key, recursive: false)).items }
        return metadata(try await getItems("/library/metadata/\(id)/children"))
    }

    public func seasons(seriesId: String) async throws -> [MediaItem] {
        metadata(try await getItems("/library/metadata/\(seriesId)/children")).filter { $0.kind == .season }
    }

    public func seriesProviderIds(_ seriesId: String) async -> [String: String]? {
        if let cached = seriesIdsCache[seriesId] { return cached }
        guard let ids = try? await item(seriesId).providerIds else { return nil }
        seriesIdsCache[seriesId] = ids
        return ids
    }

    public func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] {
        async let seriesIds = seriesProviderIds(seriesId)
        let path = seasonId.map { "/library/metadata/\($0)/children" } ?? "/library/metadata/\(seriesId)/allLeaves"
        var episodes = metadata(try await getItems(path))
        let ids = await seriesIds
        for i in episodes.indices { episodes[i].seriesProviderIds = ids }
        return episodes
    }

    public func nextUp(seriesId: String?) async throws -> [MediaItem] {
        if let seriesId {
            let j = try await itemJSON(seriesId)
            return j["OnDeck"]["Metadata"].array.map { PlexMapper.item($0, serverId: account.id) }
        }
        return metadata(try await getItems("/library/onDeck", Self.page(start: 0, size: 24))).filter { $0.kind == .episode }
    }

    public func similar(to id: String) async throws -> [MediaItem] {
        metadata(try await getItems("/library/metadata/\(id)/similar", Self.page(start: 0, size: 24)))
    }

    public func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        let j = try await getItems("/hubs/search", [("query", t), ("limit", String(limit)), ("includeCollections", "1")])
        return PlexMapper.searchResults(j, serverId: account.id)
    }

    public func genres(parentId: String?) async throws -> [String] {
        let keys: [String]
        if let k = sectionKey(parentId) { keys = [k] }
        else { keys = try await sections().filter { ["movies", "tvshows"].contains($0.collectionType ?? "") }.compactMap { sectionKey($0.itemId) } }
        var names: [String] = []
        for k in keys {
            let j = try await get("/library/sections/\(k)/genre")
            for d in j["MediaContainer"]["Directory"].array { if let t = d["title"].text, !names.contains(t) { names.append(t) } }
        }
        return names.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    // MARK: - Images

    public nonisolated func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? {
        guard let path = tag, !path.isEmpty else { return nil }
        return transcodeURL(path, maxWidth: maxWidth)
    }

    nonisolated func transcodeURL(_ path: String, maxWidth: Int?) -> URL? {
        if let w = maxWidth {
            return try? url("/photo/:/transcode", [("width", String(w)), ("height", String(w * 2)), ("minSize", "1"),
                                                    ("upscale", "0"), ("url", path), ("X-Plex-Token", token)])
        }
        if path.lowercased().hasPrefix("http") { return URL(string: path) }
        return try? url(path, [("X-Plex-Token", token)])
    }

    public nonisolated func personImageURL(_ person: Person, maxWidth: Int?) -> URL? {
        guard let t = person.imageTag else { return nil }
        if t.lowercased().hasPrefix("http") { return URL(string: t) }
        return transcodeURL(t, maxWidth: maxWidth)
    }

    // MARK: - Playback

    public func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource {
        async let seriesIds = seriesProviderIds(of: item)
        let j = try await itemJSON(item.ref.itemId)
        var mapped = PlexMapper.item(j, serverId: account.id)
        if let ids = await seriesIds { mapped.seriesProviderIds = ids }
        let media = j["Media"][0]
        let part = media["Part"][0]
        guard let key = part["key"].text, let playURL = try? url(key, [("X-Plex-Token", token)]) else {
            throw MediaServerError.unsupported("没有可播放的文件")
        }
        // Remember the chosen tracks server-side (other Plex clients resume with them).
        if let partId = part["id"].string, audioStream != nil || subtitleStream != nil {
            _ = try? await send("/library/parts/\(partId)", [("audioStreamID", audioStream.map(String.init)),
                                                             ("subtitleStreamID", subtitleStream.map(String.init)), ("allParts", "1")],
                                method: "PUT")
        }
        var ps = PlaybackSource(item: mapped, url: playURL)
        var headers = Self.plexHeaders(token: nil)
        headers["Accept"] = nil
        headers["User-Agent"] = ArohaClientInfo.userAgent
        ps.headers = headers
        ps.mediaSourceId = part["id"].string
        ps.playSessionId = UUID().uuidString.lowercased()
        ps.isDirectPlay = true
        ps.startPosition = startPosition ?? mapped.user.position
        ps.duration = PlexMapper.ms(part["duration"]) ?? PlexMapper.ms(media["duration"]) ?? mapped.runtime
        ps.streams = PlexMapper.streams(part["Stream"].array) { k in try? self.url(k, [("X-Plex-Token", self.token)]) }
        ps.chapters = PlexMapper.chapters(j)
        ps.markers = PlexMapper.markers(j)
        return ps
    }

    public func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {
        let state = switch report {
        case .started, .progress: paused ? "paused" : "playing"
        case .paused: paused ? "paused" : "playing"
        case .stopped: "stopped"
        }
        let id = source.item.ref.itemId
        let q: [(String, String?)] = [("ratingKey", id), ("key", "/library/metadata/\(id)"), ("state", state),
                                      ("time", String(Int((max(0, position) * 1000).rounded()))),
                                      ("duration", source.duration.map { String(Int($0 * 1000)) }),
                                      ("playbackTime", String(Int(max(0, position) * 1000))), ("hasMDE", "1")]
        var h: [String: String] = [:]
        if let s = source.playSessionId { h["X-Plex-Session-Identifier"] = s }
        do { _ = try await send("/:/timeline", q, headers: h) }
        catch { Log.warn("plex", "timeline \(state) failed: \(error.localizedDescription)") }
    }

    /// Every scrobble counts as a play, so it is never repeated blindly. `WatchSync` asks the server before a retry.
    public func setPlayed(_ itemId: String, _ played: Bool) async throws {
        _ = try await send(played ? "/:/scrobble" : "/:/unscrobble",
                           [("identifier", "com.plexapp.plugins.library"), ("key", itemId)], once: true)
    }

    /// Plex has no favourites; a 10-star user rating stands in for one.
    public func setFavorite(_ itemId: String, _ favorite: Bool) async throws {
        _ = try await send("/:/rate", [("identifier", "com.plexapp.plugins.library"), ("key", itemId),
                                       ("rating", favorite ? "10" : "-1")], method: "PUT")
    }
}
