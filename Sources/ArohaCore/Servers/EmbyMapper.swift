import Foundation

/// MediaBrowser (Emby / Jellyfin) `BaseItemDto` JSON → neutral models. Pure; unit-tested on fixtures.
public enum EmbyMapper {
    static let ticksPerSecond = 10_000_000.0

    public static func seconds(ticks: JSONValue) -> Double? { ticks.double.map { $0 / ticksPerSecond } }
    public static func ticks(_ seconds: Double) -> Int64 { Int64((seconds * ticksPerSecond).rounded()) }

    public static func kind(_ type: String?) -> ItemKind {
        switch type ?? "" {
        case "Movie": .movie
        case "Series": .series
        case "Season": .season
        case "Episode": .episode
        case "Video", "Trailer": .video
        case "BoxSet": .collection
        case "Folder", "CollectionFolder", "UserView", "AggregateFolder", "PhotoAlbum": .folder
        case "Playlist", "PlaylistsFolder", "ManualPlaylistsFolder": .playlist
        case "MusicArtist": .musicArtist
        case "MusicAlbum": .musicAlbum
        case "Audio", "AudioBook": .track
        case "MusicVideo": .musicVideo
        case "TvChannel", "LiveTvChannel": .liveChannel
        case "Program", "LiveTvProgram": .liveProgram
        case "Recording", "TvRecording": .recording
        case "Person": .person
        default: .unknown
        }
    }

    public static func typeName(_ kind: ItemKind) -> [String] {
        switch kind {
        case .movie: ["Movie"]
        case .series: ["Series"]
        case .season: ["Season"]
        case .episode: ["Episode"]
        case .video: ["Video"]
        case .collection: ["BoxSet"]
        case .folder: ["Folder"]
        case .playlist: ["Playlist"]
        case .musicArtist: ["MusicArtist"]
        case .musicAlbum: ["MusicAlbum"]
        case .track: ["Audio"]
        case .musicVideo: ["MusicVideo"]
        case .liveChannel: ["TvChannel"]
        case .liveProgram: ["Program"]
        case .recording: ["Recording"]
        case .person: ["Person"]
        case .unknown: []
        }
    }

    static func imageKind(_ key: String) -> ImageKind? {
        switch key {
        case "Primary": .primary
        case "Backdrop": .backdrop
        case "Thumb": .thumb
        case "Logo": .logo
        case "Banner": .banner
        case "Art": .art
        default: nil
        }
    }

    static func imageTypeName(_ kind: ImageKind) -> String {
        switch kind {
        case .primary: "Primary"
        case .backdrop: "Backdrop"
        case .thumb: "Thumb"
        case .logo: "Logo"
        case .banner: "Banner"
        case .art: "Art"
        }
    }

    public static func item(_ j: JSONValue, serverId: String) -> MediaItem {
        let id = j["Id"].string ?? ""
        let kind = kind(j["Type"].string)
        var m = MediaItem(ref: ItemRef(serverId: serverId, itemId: id), kind: kind, title: j["Name"].string ?? "")
        m.sortTitle = j["SortName"].text
        m.originalTitle = j["OriginalTitle"].text
        m.overview = j["Overview"].text
        m.taglines = j["Taglines"].strings
        m.year = j["ProductionYear"].int
        m.premiereDate = ServerDates.parse(j["PremiereDate"].string)
        m.endDate = ServerDates.parse(j["EndDate"].string)
        m.dateAdded = ServerDates.parse(j["DateCreated"].string)
        m.runtime = seconds(ticks: j["RunTimeTicks"]).flatMap { $0 > 0 ? $0 : nil }
        m.communityRating = j["CommunityRating"].double
        m.criticRating = j["CriticRating"].double
        m.officialRating = j["OfficialRating"].text
        m.genres = j["Genres"].strings
        m.studios = j["Studios"].array.compactMap { $0["Name"].text }
        m.tags = j["Tags"].strings.isEmpty ? j["TagItems"].array.compactMap { $0["Name"].text } : j["Tags"].strings
        m.people = j["People"].array.compactMap { p in
            guard let pid = p["Id"].string, let name = p["Name"].text else { return nil }
            return Person(id: pid, name: name, role: p["Role"].text, type: p["Type"].text, imageTag: p["PrimaryImageTag"].text)
        }
        for (k, v) in j["ProviderIds"].object { if let s = v.text { m.providerIds[k.lowercased()] = s } }

        m.parentId = j["ParentId"].text
        m.seriesId = j["SeriesId"].text
        m.seriesTitle = j["SeriesName"].text
        m.seasonId = j["SeasonId"].text
        m.seasonTitle = j["SeasonName"].text
        m.index = j["IndexNumber"].int
        m.parentIndex = j["ParentIndexNumber"].int
        m.childCount = j["ChildCount"].int ?? j["RecursiveItemCount"].int
        m.albumArtist = j["AlbumArtist"].text
        m.artists = j["Artists"].strings.isEmpty ? j["ArtistItems"].array.compactMap { $0["Name"].text } : j["Artists"].strings
        m.album = j["Album"].text
        m.albumId = j["AlbumId"].text
        m.collectionType = j["CollectionType"].text
        m.channelNumber = j["ChannelNumber"].text ?? j["Number"].text
        m.container = j["Container"].text
        m.path = j["Path"].text

        // Images
        for (k, v) in j["ImageTags"].object { if let ik = imageKind(k), let tag = v.text { m.images[ik] = tag } }
        m.backdrops = j["BackdropImageTags"].strings
        if m.images[.backdrop] == nil, let b = m.backdrops.first { m.images[.backdrop] = b }
        // Fallback: an episode / season shows its series' art; a track its album's.
        var fallbackId: String?
        var fallback: [ImageKind: String] = [:]
        switch kind {
        case .episode, .season:
            fallbackId = m.seriesId ?? j["ParentBackdropItemId"].text
            if let t = j["SeriesPrimaryImageTag"].text { fallback[.primary] = t }
            if j["ParentBackdropItemId"].text == fallbackId, let t = j["ParentBackdropImageTags"].strings.first { fallback[.backdrop] = t }
            if j["ParentThumbItemId"].text == fallbackId, let t = j["ParentThumbImageTag"].text { fallback[.thumb] = t }
            if j["ParentLogoItemId"].text == fallbackId, let t = j["ParentLogoImageTag"].text { fallback[.logo] = t }
        case .track, .musicVideo:
            fallbackId = m.albumId
            if let t = j["AlbumPrimaryImageTag"].text { fallback[.primary] = t }
        case .liveProgram:
            fallbackId = j["ChannelId"].text
            if let t = j["ChannelPrimaryImageTag"].text { fallback[.primary] = t }
        default:
            if let pid = j["ParentBackdropItemId"].text, let t = j["ParentBackdropImageTags"].strings.first {
                fallbackId = pid; fallback[.backdrop] = t
            }
        }
        if fallbackId != nil, !fallback.isEmpty { m.imageFallbackItemId = fallbackId; m.imageFallbackTags = fallback }

        // User data
        let u = j["UserData"]
        if !u.isNull {
            m.user = UserState(played: u["Played"].bool ?? false,
                               favorite: u["IsFavorite"].bool ?? false,
                               position: seconds(ticks: u["PlaybackPositionTicks"]) ?? 0,
                               playCount: u["PlayCount"].int ?? 0,
                               unplayedCount: u["UnplayedItemCount"].int,
                               lastPlayed: ServerDates.parse(u["LastPlayedDate"].string))
        }

        // Video info: top-level MediaStreams (detail) or the first media source.
        let streams = j["MediaStreams"].array.isEmpty ? j["MediaSources"][0]["MediaStreams"].array : j["MediaStreams"].array
        if let v = streams.first(where: { $0["Type"].string == "Video" }) {
            m.width = v["Width"].int
            m.height = v["Height"].int
            m.videoCodec = v["Codec"].text
            m.isHDR = isHDR(v)
        }
        if let a = streams.first(where: { $0["Type"].string == "Audio" && $0["IsDefault"].bool == true })
            ?? streams.first(where: { $0["Type"].string == "Audio" }) {
            m.audioCodec = a["Codec"].text
        }
        if m.width == nil { m.width = j["Width"].int.flatMap { $0 > 0 ? $0 : nil } }
        if m.height == nil { m.height = j["Height"].int.flatMap { $0 > 0 ? $0 : nil } }
        if m.container == nil { m.container = j["MediaSources"][0]["Container"].text }
        return m
    }

    /// Emby: VideoRange "HDR" / "HDR 10" / ExtendedVideoType "DolbyVision"…; Jellyfin: VideoRange "HDR", VideoRangeType "HDR10"/"DOVI"/"HLG".
    static func isHDR(_ v: JSONValue) -> Bool {
        let nonHDR: Set<String> = [
            "SDR", "UNKNOWN", "NONE", "NA", "N/A",
            "BT709", "BT.709", "REC709", "REC.709", "BT601", "BT.601", "SMPTE170M",
        ]
        for key in ["VideoRangeType", "VideoRange", "ExtendedVideoType"] {
            if let r = v[key].text?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
               !r.isEmpty, !nonHDR.contains(r) {
                return true
            }
        }
        return false
    }

    public static func library(_ j: JSONValue, serverId: String) -> Library {
        Library(serverId: serverId, itemId: j["Id"].string ?? "", name: j["Name"].string ?? "",
                collectionType: j["CollectionType"].text, imageTag: j["ImageTags"]["Primary"].text)
    }

    /// `MediaStreams` → player streams. `subtitleURL(index, codec, deliveryUrl)` builds the external delivery URL.
    static func streams(_ arr: [JSONValue], subtitleURL: (Int, String?, String?) -> URL?) -> [MediaStream] {
        arr.compactMap { s in
            let kind: MediaStream.Kind
            switch s["Type"].string {
            case "Video": kind = .video
            case "Audio": kind = .audio
            case "Subtitle": kind = .subtitle
            default: return nil
            }
            guard let idx = s["Index"].int else { return nil }
            var m = MediaStream(index: idx, kind: kind)
            m.codec = s["Codec"].text
            m.language = s["Language"].text
            m.title = s["DisplayTitle"].text ?? s["Title"].text
            m.isDefault = s["IsDefault"].bool ?? false
            m.isForced = s["IsForced"].bool ?? false
            m.isExternal = s["IsExternal"].bool ?? false
            m.channels = s["Channels"].int
            if kind == .subtitle, m.isExternal {
                m.deliveryURL = subtitleURL(idx, m.codec, s["DeliveryUrl"].text)
            }
            return m
        }
    }

    static func chapters(_ arr: [JSONValue]) -> [Chapter] {
        arr.compactMap { c in
            guard let start = seconds(ticks: c["StartPositionTicks"]) else { return nil }
            // Emby lists its intro/credits markers among chapters; they are not chapters.
            if let t = c["MarkerType"].string, t != "Chapter" { return nil }
            return Chapter(start: start, title: c["Name"].text)
        }
    }

    /// Emby chapter markers (MarkerType IntroStart / IntroEnd / CreditsStart), else chapter names ("Opening", "OP",
    /// "片头", "Ending", "ED", "片尾").
    public static func markers(chapters arr: [JSONValue], runtime: Double?) -> [Marker] {
        var result: [Marker] = []
        var introStart: Double?, introEnd: Double?, creditsStart: Double?, creditsEnd: Double?
        for c in arr {
            guard let t = seconds(ticks: c["StartPositionTicks"]) else { continue }
            switch c["MarkerType"].string {
            case "IntroStart": introStart = t
            case "IntroEnd": introEnd = t
            case "CreditsStart": creditsStart = t
            case "CreditsEnd": creditsEnd = t
            default: break
            }
        }
        if let s = introStart, let e = introEnd, e > s { result.append(Marker(kind: .intro, start: s, end: e)) }
        let chs = chapters(arr).sorted { $0.start < $1.start }
        // A lone CreditsStart says nothing about a post-credits scene. Never invent an end at EOF.
        if let s = creditsStart, let e = creditsEnd, e > s { result.append(Marker(kind: .credits, start: s, end: e)) }
        let explicit = Set(result.map(\.kind))
        for (i, c) in chs.enumerated() {
            let name = (c.title ?? "").lowercased().trimmingCharacters(in: .whitespaces)
            let hasBoundary = i + 1 < chs.count
            let end = hasBoundary ? chs[i + 1].start : (runtime ?? c.start)
            guard end > c.start else { continue }
            if ["op", "opening", "intro", "片头", "オープニング"].contains(name) || name.hasPrefix("opening") {
                if hasBoundary, !explicit.contains(.intro) { result.append(Marker(kind: .intro, start: c.start, end: end)) }
            } else if ["ed", "ending", "credits", "outro", "片尾", "エンディング"].contains(name) || name.hasPrefix("ending") {
                if hasBoundary, !explicit.contains(.credits) { result.append(Marker(kind: .credits, start: c.start, end: end)) }
            } else if ["recap", "previously", "前情提要"].contains(name) {
                result.append(Marker(kind: .recap, start: c.start, end: end))
            } else if ["preview", "next", "预告"].contains(name) {
                result.append(Marker(kind: .preview, start: c.start, end: end))
            }
        }
        return result
    }

    /// Jellyfin `/MediaSegments/{id}` → markers.
    public static func segmentMarkers(_ j: JSONValue) -> [Marker] {
        j["Items"].array.compactMap { s in
            let kind: Marker.Kind
            switch s["Type"].string?.lowercased() {
            case "intro": kind = .intro
            case "outro", "credits": kind = .credits
            case "recap": kind = .recap
            case "preview": kind = .preview
            default: return nil
            }
            guard let a = seconds(ticks: s["StartTicks"]), let b = seconds(ticks: s["EndTicks"]), b > a else { return nil }
            return Marker(kind: kind, start: a, end: b)
        }
    }

    static func program(_ j: JSONValue) -> GuideProgram? {
        guard let id = j["Id"].string, let ch = j["ChannelId"].string,
              let s = ServerDates.parse(j["StartDate"].string), let e = ServerDates.parse(j["EndDate"].string) else { return nil }
        return GuideProgram(id: id, channelId: ch, title: j["Name"].string ?? "", overview: j["Overview"].text, start: s, end: e)
    }
}
