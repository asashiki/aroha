import Foundation

/// Plex `Metadata` JSON → neutral models. Pure; unit-tested on fixtures. Image "tags" are Plex image paths
/// (`/library/metadata/1/thumb/123`), resolved by `PlexClient.imageURL`.
public enum PlexMapper {
    /// Library ids are section keys prefixed so they never collide with rating keys.
    public static let sectionPrefix = "section-"

    public static func kind(_ type: String?) -> ItemKind {
        switch type ?? "" {
        case "movie": .movie
        case "show": .series
        case "season": .season
        case "episode": .episode
        case "clip", "video": .video
        case "collection": .collection
        case "playlist": .playlist
        case "artist": .musicArtist
        case "album": .musicAlbum
        case "track": .track
        case "person", "actor", "director": .person
        case "photo", "photoalbum", "folder": .folder
        default: .unknown
        }
    }

    /// Plex metadata type numbers for `?type=`.
    public static func typeNumber(_ kind: ItemKind) -> Int? {
        switch kind {
        case .movie: 1
        case .series: 2
        case .season: 3
        case .episode: 4
        case .musicArtist: 8
        case .musicAlbum: 9
        case .track: 10
        case .collection: 18
        case .video: 1
        default: nil
        }
    }

    public static func collectionType(_ sectionType: String?) -> String? {
        switch sectionType ?? "" {
        case "movie": "movies"
        case "show": "tvshows"
        case "artist": "music"
        case "photo": "homevideos"
        case let t: t.isEmpty ? nil : t
        }
    }

    static func ms(_ v: JSONValue) -> Double? { v.double.map { $0 / 1000 } }

    public static func library(_ j: JSONValue, serverId: String) -> Library {
        Library(serverId: serverId, itemId: sectionPrefix + (j["key"].string ?? ""), name: j["title"].string ?? "",
                collectionType: collectionType(j["type"].string), imageTag: j["thumb"].text ?? j["composite"].text)
    }

    public static func item(_ j: JSONValue, serverId: String) -> MediaItem {
        let kind = kind(j["type"].string)
        let id = j["ratingKey"].string ?? j["id"].string ?? ""
        var m = MediaItem(ref: ItemRef(serverId: serverId, itemId: id), kind: kind, title: j["title"].string ?? j["tag"].string ?? "")
        m.sortTitle = j["titleSort"].text
        m.originalTitle = j["originalTitle"].text
        m.overview = j["summary"].text
        if let t = j["tagline"].text { m.taglines = [t] }
        m.year = j["year"].int
        m.premiereDate = ServerDates.parse(j["originallyAvailableAt"].string)
        m.dateAdded = j["addedAt"].double.map { Date(timeIntervalSince1970: $0) }
        m.runtime = ms(j["duration"]).flatMap { $0 > 0 ? $0 : nil }
        m.communityRating = j["audienceRating"].double ?? j["rating"].double
        m.criticRating = j["rating"].double.map { $0 * 10 }
        m.officialRating = j["contentRating"].text
        m.genres = j["Genre"].array.compactMap { $0["tag"].text }
        m.studios = j["studio"].text.map { [$0] } ?? []
        m.tags = j["Label"].array.compactMap { $0["tag"].text }
        var people: [Person] = []
        for (key, type) in [("Role", "Actor"), ("Director", "Director"), ("Writer", "Writer"), ("Producer", "Producer")] {
            for p in j[key].array {
                guard let name = p["tag"].text else { continue }
                let pid = p["id"].string ?? p["filter"].string ?? name
                people.append(Person(id: pid, name: name, role: type == "Actor" ? p["role"].text : type,
                                     type: type, imageTag: p["thumb"].text))
            }
        }
        m.people = people
        // Guid: [{ "id": "imdb://tt123" }, { "id": "tmdb://456" }]
        for g in j["Guid"].array {
            guard let s = g["id"].string, let r = s.range(of: "://") else { continue }
            m.providerIds[String(s[..<r.lowerBound]).lowercased()] = String(s[r.upperBound...])
        }

        switch kind {
        case .episode:
            m.seriesId = j["grandparentRatingKey"].text
            m.seriesTitle = j["grandparentTitle"].text
            m.seasonId = j["parentRatingKey"].text
            m.seasonTitle = j["parentTitle"].text
            m.parentId = m.seasonId
        case .season:
            m.seriesId = j["parentRatingKey"].text
            m.seriesTitle = j["parentTitle"].text
            m.parentId = m.seriesId
        case .track:
            m.albumId = j["parentRatingKey"].text
            m.album = j["parentTitle"].text
            m.albumArtist = j["grandparentTitle"].text
            m.artists = [j["originalTitle"].text ?? j["grandparentTitle"].text].compactMap { $0 }
            m.originalTitle = nil
            m.parentId = m.albumId
        case .musicAlbum:
            m.albumArtist = j["parentTitle"].text
            m.artists = m.albumArtist.map { [$0] } ?? []
            m.parentId = j["parentRatingKey"].text
        default:
            m.parentId = j["parentRatingKey"].text ?? j["librarySectionID"].string.map { sectionPrefix + $0 }
        }
        m.index = j["index"].int
        m.parentIndex = j["parentIndex"].int
        m.childCount = j["leafCount"].int ?? j["childCount"].int

        // Images
        if let t = j["thumb"].text { m.images[.primary] = t }
        if let a = j["art"].text { m.images[.backdrop] = a; m.backdrops = [a] }
        if let b = j["banner"].text { m.images[.banner] = b }
        for img in j["Image"].array {
            guard let url = img["url"].text else { continue }
            switch img["type"].string {
            case "clearLogo": m.images[.logo] = url
            case "background": if m.images[.backdrop] == nil { m.images[.backdrop] = url; m.backdrops = [url] }
            case "snapshot": m.images[.thumb] = url
            default: break
            }
        }
        if kind == .episode {
            if let t = m.images[.primary] { m.images[.thumb] = t }
            m.imageFallbackItemId = m.seriesId
            if let t = j["grandparentThumb"].text { m.imageFallbackTags[.primary] = t }
            if let a = j["grandparentArt"].text { m.imageFallbackTags[.backdrop] = a }
        } else if kind == .season {
            m.imageFallbackItemId = m.seriesId
            if let a = j["parentArt"].text ?? j["art"].text { m.imageFallbackTags[.backdrop] = a }
            if let t = j["parentThumb"].text { m.imageFallbackTags[.primary] = t }
        } else if kind == .track {
            m.imageFallbackItemId = m.albumId
            if let t = j["parentThumb"].text { m.imageFallbackTags[.primary] = t }
            if let a = j["grandparentArt"].text { m.imageFallbackTags[.backdrop] = a }
        }
        if m.imageFallbackTags.isEmpty { m.imageFallbackItemId = nil }

        // User state
        let viewCount = j["viewCount"].int ?? 0
        var u = UserState()
        u.playCount = viewCount
        u.position = ms(j["viewOffset"]) ?? 0
        u.lastPlayed = j["lastViewedAt"].double.map { Date(timeIntervalSince1970: $0) }
        u.favorite = (j["userRating"].double ?? 0) >= 10
        if let leaves = j["leafCount"].int {
            let viewed = j["viewedLeafCount"].int ?? 0
            u.unplayedCount = max(0, leaves - viewed)
            u.played = leaves > 0 && viewed >= leaves
        } else {
            u.played = viewCount > 0
        }
        m.user = u

        // Media
        let media = j["Media"][0]
        if !media.isNull {
            m.container = media["container"].text
            m.width = media["width"].int
            m.height = media["height"].int
            m.videoCodec = media["videoCodec"].text
            m.audioCodec = media["audioCodec"].text
            let part = media["Part"][0]
            m.path = part["file"].text
            if let v = part["Stream"].array.first(where: { $0["streamType"].int == 1 }) { m.isHDR = isHDR(v) }
            if media["videoDynamicRange"].text.map({ $0.uppercased() != "SDR" }) == true { m.isHDR = true }
        }
        return m
    }

    static func isHDR(_ s: JSONValue) -> Bool {
        if s["DOVIPresent"].bool == true { return true }
        let trc = (s["colorTrc"].string ?? "").lowercased()
        if trc == "smpte2084" || trc == "arib-std-b67" { return true }
        let title = (s["displayTitle"].string ?? "").uppercased()
        return title.contains("HDR") || title.contains("DOVI") || title.contains("DOLBY VISION")
    }

    /// Part streams → player streams. `deliver(key)` turns a stream `key` into an authorised URL.
    static func streams(_ arr: [JSONValue], deliver: (String) -> URL?) -> [MediaStream] {
        arr.compactMap { s in
            let kind: MediaStream.Kind
            switch s["streamType"].int {
            case 1: kind = .video
            case 2: kind = .audio
            case 3: kind = .subtitle
            default: return nil
            }
            guard let id = s["id"].int else { return nil }
            var m = MediaStream(index: id, kind: kind)
            m.codec = s["codec"].text
            m.language = s["languageCode"].text ?? s["languageTag"].text
            m.title = s["displayTitle"].text ?? s["extendedDisplayTitle"].text ?? s["title"].text
            m.isDefault = s["default"].bool ?? s["selected"].bool ?? false
            m.isForced = s["forced"].bool ?? false
            m.channels = s["channels"].int
            if kind == .subtitle, let key = s["key"].text {
                m.isExternal = true
                m.deliveryURL = deliver(key)
            }
            return m
        }
    }

    public static func markers(_ j: JSONValue) -> [Marker] {
        j["Marker"].array.compactMap { mk in
            let kind: Marker.Kind
            switch mk["type"].string {
            case "intro": kind = .intro
            case "credits": kind = .credits
            default: return nil
            }
            guard let a = ms(mk["startTimeOffset"]), let b = ms(mk["endTimeOffset"]), b > a else { return nil }
            return Marker(kind: kind, start: a, end: b)
        }
    }

    public static func chapters(_ j: JSONValue) -> [Chapter] {
        j["Chapter"].array.compactMap { c in ms(c["startTimeOffset"]).map { Chapter(start: $0, title: c["tag"].text) } }
    }

    /// `/hubs/search` → items (hub "Metadata" and person "Directory" entries).
    public static func searchResults(_ j: JSONValue, serverId: String) -> [MediaItem] {
        var out: [MediaItem] = []
        for hub in j["MediaContainer"]["Hub"].array {
            for m in hub["Metadata"].array { out.append(item(m, serverId: serverId)) }
            for d in hub["Directory"].array where ["actor", "director", "person"].contains(hub["type"].string ?? d["type"].string ?? "") {
                let id = d["id"].string ?? d["ratingKey"].string ?? d["tag"].string ?? ""
                var p = MediaItem(ref: ItemRef(serverId: serverId, itemId: id), kind: .person, title: d["tag"].string ?? d["title"].string ?? "")
                if let t = d["thumb"].text { p.images[.primary] = t }
                out.append(p)
            }
        }
        return out
    }
}
