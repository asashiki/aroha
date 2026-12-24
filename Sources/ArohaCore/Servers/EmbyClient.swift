import Foundation

/// Emby and Jellyfin (same MediaBrowser API). Differences handled here: auth header (`X-Emby-Authorization` +
/// `X-Emby-Token` vs Jellyfin's `Authorization: MediaBrowser …, Token=`), intro/credits (Emby chapter markers vs
/// Jellyfin `/MediaSegments`).
public actor EmbyClient: MediaServerClient {
    public nonisolated let account: ServerAccount
    public nonisolated let flavor: ServerKind
    nonisolated let base: String
    nonisolated let token: String
    var userId: String { account.userId }
    /// Successful series lookups only, so a failed one is retried.
    private var seriesIdsCache: [String: [String: String]] = [:]

    /// Fields asked for on list pages (cheap) and on detail pages (everything).
    static let listFields = "PrimaryImageAspectRatio,Overview,Genres,ProviderIds,DateCreated,ChildCount,RecursiveItemCount,ProductionYear,PremiereDate,SortName,OriginalTitle,CommunityRating,OfficialRating,BasicSyncInfo"
    static let detailFields = listFields + ",People,Studios,Taglines,Tags,MediaStreams,MediaSources,Chapters,Path,EndDate,CriticRating,ExternalUrls,RemoteTrailers"
    static let imageQuery: [(String, String?)] = [("EnableImageTypes", "Primary,Backdrop,Thumb,Logo"), ("ImageTypeLimit", "1")]

    public init(account: ServerAccount, token: String) {
        self.account = account
        self.flavor = account.kind == .jellyfin ? .jellyfin : .emby
        self.token = token
        var b = account.url
        while b.hasSuffix("/") { b.removeLast() }
        self.base = b
    }

    // MARK: - Auth header

    static func authorization(token: String?) -> String {
        var s = "MediaBrowser Client=\"\(ArohaClientInfo.name)\", Device=\"\(ArohaClientInfo.deviceName)\", DeviceId=\"\(ArohaClientInfo.deviceId)\", Version=\"\(ArohaClientInfo.version)\""
        if let token { s += ", Token=\"\(token)\"" }
        return s
    }

    static func applyAuth(_ r: inout URLRequest, kind: ServerKind, token: String?) {
        let value = authorization(token: token)
        if kind == .jellyfin {
            r.setValue(value, forHTTPHeaderField: "Authorization")
        } else {
            r.setValue(value, forHTTPHeaderField: "X-Emby-Authorization")
            if let token { r.setValue(token, forHTTPHeaderField: "X-Emby-Token") }
        }
        r.setValue("application/json", forHTTPHeaderField: "Accept")
    }

    // MARK: - Transport

    nonisolated func url(_ path: String, _ query: [(String, String?)] = []) throws -> URL {
        guard var c = URLComponents(string: base + path) else { throw MediaServerError.badURL(base + path) }
        c.setQuery(query)
        guard let u = c.url else { throw MediaServerError.badURL(base + path) }
        return u
    }

    func send(_ path: String, _ query: [(String, String?)] = [], method: String = "GET", body: [String: Any]? = nil) async throws -> JSONValue {
        var r = URLRequest(url: try url(path, query))
        r.httpMethod = method
        Self.applyAuth(&r, kind: flavor, token: token)
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        let (data, _) = try await HTTPTransport.send(r)
        if data.isEmpty { return .null }
        return try JSONValue.parse(data)
    }

    func get(_ path: String, _ query: [(String, String?)] = []) async throws -> JSONValue { try await send(path, query) }

    func map(_ arr: [JSONValue]) -> [MediaItem] { arr.map { EmbyMapper.item($0, serverId: account.id) } }
    func mapItems(_ j: JSONValue) -> [MediaItem] { map(j["Items"].array) }

    // MARK: - Browsing

    public func libraries() async throws -> [Library] {
        let j = try await get("/Users/\(userId)/Views")
        return j["Items"].array.map { EmbyMapper.library($0, serverId: account.id) }
    }

    public func homeSections() async throws -> [HomeSection] {
        let libs = (try? await libraries()) ?? []
        async let resumeJ = get("/Users/\(userId)/Items/Resume",
                                [("Limit", "24"), ("MediaTypes", "Video"), ("Recursive", "true"), ("Fields", Self.listFields)] + Self.imageQuery)
        async let nextJ = get("/Shows/NextUp", [("UserId", userId), ("Limit", "24"), ("Fields", Self.listFields)] + Self.imageQuery)

        let latestLibs = libs.filter { !["playlists", "livetv", "boxsets", "books", "photos", "folders"].contains($0.collectionType ?? "") }
        let latest: [(Int, [MediaItem])] = await withTaskGroup(of: (Int, [MediaItem]).self) { group in
            for (i, lib) in latestLibs.enumerated() {
                group.addTask {
                    let j = try? await self.get("/Users/\(self.userId)/Items/Latest",
                                                [("ParentId", lib.itemId), ("Limit", "24"), ("GroupItems", "true"),
                                                 ("Fields", Self.listFields)] + Self.imageQuery)
                    return (i, await self.map(j?.array ?? []))
                }
            }
            var out: [(Int, [MediaItem])] = []
            for await r in group { out.append(r) }
            return out.sorted { $0.0 < $1.0 }
        }

        var sections: [HomeSection] = []
        if let r = try? await resumeJ { let items = mapItems(r); if !items.isEmpty {
            sections.append(HomeSection(id: "\(account.id)/resume", kind: .continueWatching, title: "继续观看", items: items)) } }
        if let n = try? await nextJ { let items = mapItems(n); if !items.isEmpty {
            sections.append(HomeSection(id: "\(account.id)/nextup", kind: .nextUp, title: "接下来", items: items)) } }
        for (i, items) in latest where !items.isEmpty {
            let lib = latestLibs[i]
            sections.append(HomeSection(id: "\(account.id)/latest/\(lib.itemId)", kind: .latest, title: "最新 · \(lib.name)",
                                        items: items, libraryId: lib.itemId))
        }
        if sections.isEmpty && libs.isEmpty { _ = try await resumeJ } // surface the connection error
        return sections
    }

    static func sortName(_ s: SortField) -> String {
        switch s {
        case .title: "SortName"
        case .dateAdded: "DateCreated,SortName"
        case .premiereDate: "PremiereDate,ProductionYear,SortName"
        case .communityRating: "CommunityRating,SortName"
        case .runtime: "Runtime,SortName"
        case .random: "Random"
        case .lastPlayed: "DatePlayed,SortName"
        }
    }

    nonisolated func queryItems(_ q: ItemQuery) -> [(String, String?)] {
        var filters: [String] = []
        if q.unplayedOnly { filters.append("IsUnplayed") }
        if q.favoritesOnly { filters.append("IsFavorite") }
        let types = q.kinds.flatMap(EmbyMapper.typeName)
        // Xcode 26.3 gives up on this as one expression without a type.
        let items: [(String, String?)] = [
            ("ParentId", q.parentId),
            ("IncludeItemTypes", types.isEmpty ? nil : types.joined(separator: ",")),
            ("Recursive", q.recursive ? "true" : "false"),
            ("SortBy", Self.sortName(q.sort)),
            ("SortOrder", q.ascending ? "Ascending" : "Descending"),
            ("Genres", q.genres.isEmpty ? nil : q.genres.joined(separator: "|")),
            ("Years", q.years.isEmpty ? nil : q.years.map(String.init).joined(separator: ",")),
            ("SearchTerm", q.searchTerm.flatMap { $0.isEmpty ? nil : $0 }),
            ("Filters", filters.isEmpty ? nil : filters.joined(separator: ",")),
            ("StartIndex", String(q.start)),
            ("Limit", String(q.limit)),
            ("Fields", Self.listFields),
            ("EnableTotalRecordCount", "true"),
        ]
        return items + Self.imageQuery
    }

    public func items(_ query: ItemQuery) async throws -> ItemPage {
        let j = try await get("/Users/\(userId)/Items", queryItems(query))
        let items = mapItems(j)
        return ItemPage(items: items, total: j["TotalRecordCount"].int ?? items.count)
    }

    public func item(_ id: String) async throws -> MediaItem {
        EmbyMapper.item(try await itemJSON(id), serverId: account.id)
    }

    func itemJSON(_ id: String) async throws -> JSONValue {
        try await get("/Users/\(userId)/Items/\(id)", [("Fields", Self.detailFields)])
    }

    public func children(of id: String) async throws -> [MediaItem] {
        let j = try await get("/Users/\(userId)/Items", [("ParentId", id), ("SortBy", "ParentIndexNumber,IndexNumber,SortName"),
                                                        ("SortOrder", "Ascending"), ("Fields", Self.listFields)] + Self.imageQuery)
        return mapItems(j)
    }

    public func seasons(seriesId: String) async throws -> [MediaItem] {
        mapItems(try await get("/Shows/\(seriesId)/Seasons", [("UserId", userId), ("Fields", Self.listFields)] + Self.imageQuery))
    }

    public func seriesProviderIds(_ seriesId: String) async -> [String: String]? {
        if let cached = seriesIdsCache[seriesId] { return cached }
        guard let ids = try? await item(seriesId).providerIds else { return nil }
        seriesIdsCache[seriesId] = ids
        return ids
    }

    public func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] {
        async let seriesIds = seriesProviderIds(seriesId)
        var episodes = mapItems(try await get("/Shows/\(seriesId)/Episodes",
                                              [("UserId", userId), ("SeasonId", seasonId), ("Fields", Self.listFields + ",MediaStreams")] + Self.imageQuery))
        let ids = await seriesIds
        for i in episodes.indices { episodes[i].seriesProviderIds = ids }
        return episodes
    }

    public func nextUp(seriesId: String?) async throws -> [MediaItem] {
        mapItems(try await get("/Shows/NextUp", [("UserId", userId), ("SeriesId", seriesId), ("Limit", "24"),
                                                 ("Fields", Self.listFields)] + Self.imageQuery))
    }

    public func similar(to id: String) async throws -> [MediaItem] {
        mapItems(try await get("/Items/\(id)/Similar", [("UserId", userId), ("Limit", "24"), ("Fields", Self.listFields)] + Self.imageQuery))
    }

    public func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return [] }
        async let itemsJ = get("/Users/\(userId)/Items",
                               [("SearchTerm", t), ("Recursive", "true"), ("Limit", String(limit)),
                                ("IncludeItemTypes", "Movie,Series,Episode,BoxSet,MusicAlbum,MusicArtist,Audio,MusicVideo"),
                                ("Fields", Self.listFields)] + Self.imageQuery)
        async let peopleJ = get("/Persons", [("SearchTerm", t), ("UserId", userId), ("Limit", String(min(limit, 20))),
                                             ("EnableImageTypes", "Primary"), ("ImageTypeLimit", "1")])
        let items = mapItems(try await itemsJ)
        let people = (try? await peopleJ).map(mapItems) ?? []
        var seen = Set(items.map(\.ref.itemId))
        return items + people.filter { seen.insert($0.ref.itemId).inserted }
    }

    public func genres(parentId: String?) async throws -> [String] {
        let j = try await get("/Genres", [("UserId", userId), ("ParentId", parentId), ("SortBy", "SortName"), ("Recursive", "true")])
        return j["Items"].array.compactMap { $0["Name"].text }
    }

    // MARK: - Images

    public nonisolated func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? {
        guard !itemId.isEmpty else { return nil }
        let path = kind == .backdrop || index > 0
            ? "/Items/\(itemId)/Images/\(EmbyMapper.imageTypeName(kind))/\(index)"
            : "/Items/\(itemId)/Images/\(EmbyMapper.imageTypeName(kind))"
        return try? url(path, [("tag", tag), ("maxWidth", maxWidth.map(String.init)), ("quality", "90"), ("api_key", token)])
    }

    public nonisolated func personImageURL(_ person: Person, maxWidth: Int?) -> URL? {
        guard let tag = person.imageTag else { return nil }
        return imageURL(itemId: person.id, kind: .primary, tag: tag, index: 0, maxWidth: maxWidth)
    }

    // MARK: - Playback

    static func deviceProfile() -> [String: Any] {
        [
            "MaxStreamingBitrate": 400_000_000,
            "MaxStaticBitrate": 400_000_000,
            "MusicStreamingTranscodingBitrate": 320_000,
            // mpv plays everything: one open profile per type.
            "DirectPlayProfiles": [["Type": "Video"], ["Type": "Audio"]],
            "TranscodingProfiles": [["Container": "ts", "Type": "Video", "AudioCodec": "aac,mp3,ac3", "VideoCodec": "h264,hevc",
                                     "Context": "Streaming", "Protocol": "hls"],
                                    ["Container": "mp3", "Type": "Audio", "AudioCodec": "mp3", "Context": "Streaming", "Protocol": "http"]],
            "SubtitleProfiles": [
                ["Format": "srt", "Method": "External"], ["Format": "subrip", "Method": "External"],
                ["Format": "ass", "Method": "External"], ["Format": "ssa", "Method": "External"],
                ["Format": "vtt", "Method": "External"], ["Format": "webvtt", "Method": "External"],
                ["Format": "srt", "Method": "Embed"], ["Format": "subrip", "Method": "Embed"],
                ["Format": "ass", "Method": "Embed"], ["Format": "ssa", "Method": "Embed"],
                ["Format": "pgssub", "Method": "Embed"], ["Format": "dvdsub", "Method": "Embed"],
                ["Format": "vtt", "Method": "Embed"], ["Format": "webvtt", "Method": "Embed"],
            ],
        ]
    }

    nonisolated func absolute(_ s: String) -> String {
        let low = s.lowercased()
        if low.hasPrefix("http://") || low.hasPrefix("https://") { return s }
        let rel = s.hasPrefix("/") ? s : "/" + s
        if let baseURL = URL(string: base),
           var comps = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) {
            var basePath = comps.path
            while basePath.hasSuffix("/") { basePath.removeLast() }
            if !basePath.isEmpty {
                let relLow = rel.lowercased()
                let basePathLow = basePath.lowercased()
                if relLow == basePathLow || relLow.hasPrefix(basePathLow + "/") {
                    comps.path = ""
                    comps.query = nil
                    comps.fragment = nil
                    if let origin = comps.string {
                        return origin + rel
                    }
                }
            }
        }
        return base + rel
    }

    nonisolated func withApiKey(_ s: String) -> String {
        s.contains("api_key=") ? s : s + (s.contains("?") ? "&" : "?") + "api_key=\(token)"
    }

    public func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource {
        let id = item.ref.itemId
        let start = startPosition ?? item.user.position
        var body: [String: Any] = ["DeviceProfile": Self.deviceProfile(), "UserId": userId, "IsPlayback": true,
                                   "AutoOpenLiveStream": true, "EnableDirectPlay": true, "EnableDirectStream": true,
                                   "EnableTranscoding": true, "MaxStreamingBitrate": 400_000_000,
                                   "StartTimeTicks": EmbyMapper.ticks(start)]
        if let audioStream { body["AudioStreamIndex"] = audioStream }
        if let subtitleStream { body["SubtitleStreamIndex"] = subtitleStream }
        let query: [(String, String?)] = [("UserId", userId), ("IsPlayback", "true"), ("AutoOpenLiveStream", "true"),
                                          ("StartTimeTicks", String(EmbyMapper.ticks(start))), ("MaxStreamingBitrate", "400000000"),
                                          ("AudioStreamIndex", audioStream.map(String.init)),
                                          ("SubtitleStreamIndex", subtitleStream.map(String.init))]
        async let detailJ = try? itemJSON(id)
        async let segmentsJ: JSONValue? = flavor == .jellyfin ? try? get("/MediaSegments/\(id)") : nil
        async let seriesIds = seriesProviderIds(of: item)
        let info = try await send("/Items/\(id)/PlaybackInfo", query, method: "POST", body: body)
        let detail = await detailJ
        if let code = info["ErrorCode"].text { throw MediaServerError.http(200, "PlaybackInfo: \(code)") }
        let sources = info["MediaSources"].array
        guard let src = sources.first(where: { $0["SupportsDirectPlay"].bool == true || $0["SupportsDirectStream"].bool == true })
                ?? sources.first else {
            throw MediaServerError.decoding("PlaybackInfo 没有返回片源")
        }
        let msid = src["Id"].text
        let session = info["PlaySessionId"].text
        let isAudio = item.kind == .track || detail?["MediaType"].string == "Audio"

        // URL: server's DirectStreamUrl, a remote http path (strm), or our own static stream URL; transcode last.
        var urlString: String
        var direct = true
        let canDirect = src["SupportsDirectPlay"].bool == true || src["SupportsDirectStream"].bool == true
        if canDirect, let ds = src["DirectStreamUrl"].text {
            urlString = withApiKey(absolute(ds))
        } else if canDirect, src["Protocol"].string == "Http", let p = src["Path"].text, p.lowercased().hasPrefix("http"),
                  src["IsRemote"].bool == true {
            urlString = p
        } else if canDirect {
            let streamPath = isAudio ? "/Audio/\(id)/stream" : "/Videos/\(id)/stream"
            guard var c = URLComponents(string: base + streamPath) else {
                throw MediaServerError.badURL(base + streamPath)
            }
            c.setQuery([("static", "true"), ("MediaSourceId", msid), ("PlaySessionId", session),
                        ("DeviceId", ArohaClientInfo.deviceId), ("api_key", token)])
            guard let built = c.url else { throw MediaServerError.badURL(base + streamPath) }
            urlString = built.absoluteString
        } else if let tc = src["TranscodingUrl"].text {
            urlString = withApiKey(absolute(tc))
            direct = false
        } else {
            throw MediaServerError.unsupported("没有可用的播放地址")
        }
        guard let playURL = URL(string: urlString) else { throw MediaServerError.badURL(Log.redact(urlString)) }

        var mapped = detail.map { EmbyMapper.item($0, serverId: account.id) } ?? item
        if detail == nil { mapped = item }
        if let ids = await seriesIds { mapped.seriesProviderIds = ids }
        var ps = PlaybackSource(item: mapped, url: playURL)
        ps.headers = ["User-Agent": ArohaClientInfo.userAgent]
        ps.mediaSourceId = msid
        ps.playSessionId = session
        ps.isDirectPlay = direct
        ps.startPosition = start
        ps.duration = EmbyMapper.seconds(ticks: src["RunTimeTicks"]) ?? mapped.runtime
        let streamArr = src["MediaStreams"].array.isEmpty ? (detail?["MediaStreams"].array ?? []) : src["MediaStreams"].array
        ps.streams = EmbyMapper.streams(streamArr) { [self] index, codec, delivery in
            if let delivery {
                return URL(string: self.withApiKey(self.absolute(delivery)))
            }
            let ext = Self.subtitleExtension(codec)
            return URL(string: "\(self.base)/Videos/\(id)/\(msid ?? id)/Subtitles/\(index)/Stream.\(ext)?api_key=\(self.token)")
        }
        let chapterArr = src["Chapters"].array.isEmpty ? (detail?["Chapters"].array ?? []) : src["Chapters"].array
        ps.chapters = EmbyMapper.chapters(chapterArr)
        var markers = EmbyMapper.markers(chapters: chapterArr, runtime: ps.duration)
        if let seg = await segmentsJ {
            let fromSegments = EmbyMapper.segmentMarkers(seg)
            if !fromSegments.isEmpty { markers = fromSegments }
        }
        ps.markers = markers
        return ps
    }

    static func subtitleExtension(_ codec: String?) -> String {
        switch (codec ?? "").lowercased() {
        case "subrip", "srt": "srt"
        case "ass": "ass"
        case "ssa": "ssa"
        case "webvtt", "vtt": "vtt"
        case "pgssub", "pgs": "sup"
        case "dvdsub", "vobsub": "sub"
        case "": "srt"
        case let c: c
        }
    }

    public func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {
        let path: String
        var event: String?
        switch report {
        case .started: path = "/Sessions/Playing"
        case .progress: path = "/Sessions/Playing/Progress"; event = "timeupdate"
        case .paused: path = "/Sessions/Playing/Progress"; event = paused ? "pause" : "unpause"
        case .stopped: path = "/Sessions/Playing/Stopped"
        }
        var body: [String: Any] = ["ItemId": source.item.ref.itemId, "PositionTicks": EmbyMapper.ticks(max(0, position)),
                                   "IsPaused": paused, "CanSeek": true,
                                   "PlayMethod": source.isDirectPlay ? "DirectPlay" : "Transcode"]
        if let s = source.mediaSourceId { body["MediaSourceId"] = s }
        if let s = source.playSessionId { body["PlaySessionId"] = s }
        if let event { body["EventName"] = event }
        do { _ = try await send(path, [], method: "POST", body: body) }
        catch { Log.warn("emby", "report \(report) failed: \(error.localizedDescription)") }
    }

    public func setPlayed(_ itemId: String, _ played: Bool) async throws {
        _ = try await send("/Users/\(userId)/PlayedItems/\(itemId)", [], method: played ? "POST" : "DELETE")
    }

    public func setFavorite(_ itemId: String, _ favorite: Bool) async throws {
        _ = try await send("/Users/\(userId)/FavoriteItems/\(itemId)", [], method: favorite ? "POST" : "DELETE")
    }

    // MARK: - Live TV

    public func liveChannels() async throws -> [MediaItem] {
        do {
            let j = try await get("/LiveTv/Channels", [("UserId", userId), ("EnableImageTypes", "Primary"), ("ImageTypeLimit", "1"),
                                                       ("Fields", "ChannelInfo,PrimaryImageAspectRatio"), ("SortBy", "SortName")])
            return mapItems(j)
        } catch MediaServerError.http(let code, _) where code == 404 || code == 400 || code == 500 {
            return [] // Live TV not set up.
        }
    }

    public func guide(channelIds: [String], from: Date, to: Date) async throws -> [GuideProgram] {
        guard !channelIds.isEmpty else { return [] }
        let j = try await get("/LiveTv/Programs", [("UserId", userId), ("ChannelIds", channelIds.joined(separator: ",")),
                                                   ("MinEndDate", ServerDates.iso(from)), ("MaxStartDate", ServerDates.iso(to)),
                                                   ("SortBy", "StartDate"), ("EnableImages", "false")])
        return j["Items"].array.compactMap(EmbyMapper.program)
    }

    // MARK: - Extras (not in the protocol)

    /// Music: albums of an artist.
    public func albums(artistId: String) async throws -> [MediaItem] {
        mapItems(try await get("/Users/\(userId)/Items", [("ArtistIds", artistId), ("IncludeItemTypes", "MusicAlbum"),
                                                          ("Recursive", "true"), ("SortBy", "ProductionYear,SortName"),
                                                          ("SortOrder", "Descending"), ("Fields", Self.listFields)] + Self.imageQuery))
    }

    /// Items featuring a person (actor / director).
    public func items(personId: String, limit: Int = 60) async throws -> [MediaItem] {
        mapItems(try await get("/Users/\(userId)/Items", [("PersonIds", personId), ("Recursive", "true"),
                                                          ("IncludeItemTypes", "Movie,Series"), ("SortBy", "PremiereDate,SortName"),
                                                          ("SortOrder", "Descending"), ("Limit", String(limit)),
                                                          ("Fields", Self.listFields)] + Self.imageQuery))
    }
}
