import Foundation

// MARK: - Servers

public enum ServerKind: String, Codable, Sendable, CaseIterable {
    case emby, jellyfin, plex

    public var displayName: String {
        switch self {
        case .emby: "Emby"
        case .jellyfin: "Jellyfin"
        case .plex: "Plex"
        }
    }
}

/// A signed-in server. Persisted in `servers.json` (same file the v1 app wrote); the access token lives in
/// `credentials/<tokenRef>` (0600) — never in this struct's JSON.
public struct ServerAccount: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var kind: ServerKind
    public var name: String
    /// Optional user-defined alias; falls back to `name` via `effectiveName`.
    public var displayName: String?
    public var url: String
    public var userId: String
    public var userName: String?
    public var tokenRef: String?

    public var effectiveName: String {
        let t = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? name : t
    }

    public init(id: String, kind: ServerKind, name: String, url: String, userId: String, userName: String?, tokenRef: String?, displayName: String? = nil) {
        self.id = id; self.kind = kind; self.name = name; self.displayName = displayName; self.url = url
        self.userId = userId; self.userName = userName; self.tokenRef = tokenRef
    }

    // v1's servers.json has no `kind` (Emby only) and no `displayName`.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        kind = try c.decodeIfPresent(ServerKind.self, forKey: .kind) ?? .emby
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName)
        url = try c.decode(String.self, forKey: .url)
        userId = try c.decode(String.self, forKey: .userId)
        userName = try c.decodeIfPresent(String.self, forKey: .userName)
        tokenRef = try c.decodeIfPresent(String.self, forKey: .tokenRef)
    }
}

// MARK: - Items

/// Globally unique item reference: which server, which item.
public struct ItemRef: Codable, Sendable, Hashable, CustomStringConvertible {
    public var serverId: String
    public var itemId: String
    public init(serverId: String, itemId: String) { self.serverId = serverId; self.itemId = itemId }
    public var description: String { "\(serverId)/\(itemId)" }
}

public enum ItemKind: String, Codable, Sendable {
    case movie, series, season, episode, video
    case collection, folder, playlist
    case musicArtist, musicAlbum, track, musicVideo
    case liveChannel, liveProgram, recording
    case person, unknown

    public var isPlayable: Bool {
        switch self {
        case .movie, .episode, .video, .track, .musicVideo, .liveChannel, .recording: true
        default: false
        }
    }
    public var isContainer: Bool {
        switch self {
        case .series, .season, .collection, .folder, .playlist, .musicArtist, .musicAlbum: true
        default: false
        }
    }
}

public enum ImageKind: String, Codable, Sendable {
    case primary, backdrop, thumb, logo, banner, art
}

/// Per-user state of an item.
public struct UserState: Codable, Sendable, Hashable {
    public var played: Bool = false
    public var favorite: Bool = false
    /// Resume point in seconds (0 = start).
    public var position: Double = 0
    public var playCount: Int = 0
    /// For containers: episodes / tracks not yet played.
    public var unplayedCount: Int?
    public var lastPlayed: Date?
    public init(played: Bool = false, favorite: Bool = false, position: Double = 0, playCount: Int = 0, unplayedCount: Int? = nil, lastPlayed: Date? = nil) {
        self.played = played; self.favorite = favorite; self.position = position
        self.playCount = playCount; self.unplayedCount = unplayedCount; self.lastPlayed = lastPlayed
    }
}

public struct Person: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var role: String?
    public var type: String?
    public var imageTag: String?
    public init(id: String, name: String, role: String?, type: String?, imageTag: String?) {
        self.id = id; self.name = name; self.role = role; self.type = type; self.imageTag = imageTag
    }
}

/// A media item from any server, normalised. Everything optional that a server may not send.
public struct MediaItem: Codable, Sendable, Hashable, Identifiable {
    public var ref: ItemRef
    public var id: String { ref.description }
    public var kind: ItemKind
    public var title: String
    public var sortTitle: String?
    public var originalTitle: String?
    public var overview: String?
    public var taglines: [String] = []
    public var year: Int?
    public var premiereDate: Date?
    public var endDate: Date?
    /// Seconds.
    public var runtime: Double?
    public var communityRating: Double?
    public var criticRating: Double?
    public var officialRating: String?
    public var genres: [String] = []
    public var studios: [String] = []
    public var tags: [String] = []
    public var people: [Person] = []
    /// TMDB / TVDB / IMDB / AniDB / Bangumi … ids as the server reports them (keys lower-cased).
    public var providerIds: [String: String] = [:]
    /// Provider ids of the series an episode belongs to (keys lower-cased). Optional so that items saved
    /// before this field existed still decode.
    public var seriesProviderIds: [String: String]?

    // Hierarchy
    public var parentId: String?
    public var seriesId: String?
    public var seriesTitle: String?
    public var seasonId: String?
    public var seasonTitle: String?
    /// Episode number / track number / season number (for a season).
    public var index: Int?
    /// Season number of an episode, disc number of a track.
    public var parentIndex: Int?
    public var childCount: Int?
    public var albumArtist: String?
    public var artists: [String] = []
    public var album: String?
    public var albumId: String?

    /// Image tags/keys by kind; resolve to URLs with `MediaServerClient.imageURL`.
    public var images: [ImageKind: String] = [:]
    /// Backdrop tags (several).
    public var backdrops: [String] = []
    /// Where images come from when the item has none of its own (an episode shows its series' backdrop).
    public var imageFallbackItemId: String?
    public var imageFallbackTags: [ImageKind: String] = [:]

    public var user: UserState = .init()
    public var container: String?
    public var path: String?
    public var width: Int?
    public var height: Int?
    public var isHDR: Bool = false
    public var videoCodec: String?
    public var audioCodec: String?
    public var collectionType: String?
    public var channelNumber: String?
    public var dateAdded: Date?

    public init(ref: ItemRef, kind: ItemKind, title: String) {
        self.ref = ref; self.kind = kind; self.title = title
    }

    /// "S1E3" style label for episodes.
    public var episodeLabel: String? {
        guard kind == .episode else { return nil }
        switch (parentIndex, index) {
        case let (s?, e?): return "S\(s):E\(e)"
        case let (nil, e?): return "E\(e)"
        default: return nil
        }
    }

    /// 0…1 progress for the resume bar, nil when none.
    public var progress: Double? {
        guard let runtime, runtime > 0, user.position > 0 else { return nil }
        return min(1, user.position / runtime)
    }
}

public struct Library: Codable, Sendable, Hashable, Identifiable {
    public var serverId: String
    public var itemId: String
    public var id: String { "\(serverId)/\(itemId)" }
    public var name: String
    /// movies, tvshows, music, homevideos, boxsets, livetv, playlists, mixed …
    public var collectionType: String?
    public var imageTag: String?
    public init(serverId: String, itemId: String, name: String, collectionType: String?, imageTag: String?) {
        self.serverId = serverId; self.itemId = itemId; self.name = name
        self.collectionType = collectionType; self.imageTag = imageTag
    }
}

// MARK: - Queries

public enum SortField: String, Codable, Sendable, CaseIterable {
    case title, dateAdded, premiereDate, communityRating, runtime, random, lastPlayed
}

public struct ItemQuery: Codable, Sendable, Hashable {
    public var parentId: String?
    public var kinds: [ItemKind] = []
    public var recursive: Bool = true
    public var sort: SortField = .title
    public var ascending: Bool = true
    public var genres: [String] = []
    public var years: [Int] = []
    public var searchTerm: String?
    public var unplayedOnly: Bool = false
    public var favoritesOnly: Bool = false
    public var start: Int = 0
    public var limit: Int = 100
    public init(parentId: String? = nil, kinds: [ItemKind] = [], recursive: Bool = true, sort: SortField = .title, ascending: Bool = true, start: Int = 0, limit: Int = 100) {
        self.parentId = parentId; self.kinds = kinds; self.recursive = recursive
        self.sort = sort; self.ascending = ascending; self.start = start; self.limit = limit
    }
}

public struct ItemPage: Codable, Sendable, Hashable {
    public var items: [MediaItem]
    public var total: Int
    public init(items: [MediaItem], total: Int) { self.items = items; self.total = total }
}

/// One shelf of the home page.
public struct HomeSection: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case continueWatching, nextUp, latest, custom }
    public var id: String
    public var kind: Kind
    public var title: String
    public var items: [MediaItem]
    /// For `latest`: the library it belongs to.
    public var libraryId: String?
    public init(id: String, kind: Kind, title: String, items: [MediaItem], libraryId: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.items = items; self.libraryId = libraryId
    }
}

// MARK: - Playback

public struct MediaStream: Codable, Sendable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable { case video, audio, subtitle }
    public var index: Int
    public var id: Int { index }
    public var kind: Kind
    public var codec: String?
    public var language: String?
    public var title: String?
    public var isDefault: Bool = false
    public var isForced: Bool = false
    public var isExternal: Bool = false
    /// For external subtitles: where to fetch them (already authorised).
    public var deliveryURL: URL?
    public var channels: Int?
    public init(index: Int, kind: Kind) { self.index = index; self.kind = kind }

    public var displayTitle: String {
        if let title, !title.isEmpty { return title }
        return [language, codec?.uppercased()].compactMap { $0 }.joined(separator: " · ")
    }
}

public struct Chapter: Codable, Sendable, Hashable {
    public var start: Double
    public var title: String?
    public init(start: Double, title: String?) { self.start = start; self.title = title }
}

/// Intro / credits markers (server-provided or from chapters named "Opening"/"Ending").
public struct Marker: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable { case intro, credits, recap, preview }
    public var kind: Kind
    public var start: Double
    public var end: Double
    public init(kind: Kind, start: Double, end: Double) { self.kind = kind; self.start = start; self.end = end }
}

/// Everything the player needs to play one item, resolved by the server client.
public struct PlaybackSource: Sendable, Hashable {
    public var item: MediaItem
    public var url: URL
    /// HTTP headers mpv should send (auth).
    public var headers: [String: String] = [:]
    public var mediaSourceId: String?
    public var playSessionId: String?
    public var isDirectPlay: Bool = true
    public var streams: [MediaStream] = []
    public var chapters: [Chapter] = []
    public var markers: [Marker] = []
    /// Seconds to start at.
    public var startPosition: Double = 0
    public var duration: Double?
    public init(item: MediaItem, url: URL) { self.item = item; self.url = url }
}

public enum PlaybackReport: Sendable {
    case started, progress, paused, stopped
}
