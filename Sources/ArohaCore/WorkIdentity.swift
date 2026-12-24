import Foundation

/// Aroha's own number of a work. An anime season is one work (one Bangumi subject); any other show or film is one work
/// as a whole. Servers, Bangumi, TMDB … hang on it as aliases, so it survives a rebuilt library or a new server.
public struct WorkID: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
}

/// Where a link came from. Lower wins.
public enum LinkOrigin: Int, Codable, Sendable, Comparable {
    /// The user's correction.
    case manual = 0
    /// The Bangumi id the media server reports.
    case server
    /// `bangumi_map.json` of earlier versions.
    case saved
    /// TMDB, TVDB … or offline data.
    case external
    /// A strict title search on Bangumi.
    case title
    /// An old record without any id, grouped by title. Statistics only.
    case sameTitle

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public struct Work: Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case anime, series, film, other }
    public let id: WorkID
    public var kind: Kind
    public var title: String
    public var year: Int?
    public let created: Date
}

public struct WorkAlias: Hashable, Sendable {
    public enum Namespace: String, Codable, Sendable { case server, bangumi, tmdb, tvdb, imdb, anidb }
    public let namespace: Namespace
    /// "<server>/<series or film>", "515759", "tv/209867", "movie/12".
    public let value: String
    /// nil: the whole show, a film or a subject.
    public let season: Int?
    public let episodes: ClosedRange<Int>?
    /// Number in the work = source number - offset.
    public let offset: Int
    public let work: WorkID
    public let origin: LinkOrigin
    public let created: Date
    /// When it was undone or replaced. Such rows stay, so settings saved under them can still be found.
    public internal(set) var retired: Date?
    /// The series' title when recorded.
    public let label: String?

    let row: Int
    /// The first row of the operation that wrote this one. An undo takes back a whole batch.
    let batch: Int
    /// Says what a whole show, film or subject is, as opposed to a link that sends one season somewhere else.
    let isIdentity: Bool

    /// What a row under a server's own id is about.
    var place: WorkPlace? {
        guard namespace == .server, let slash = value.firstIndex(of: "/") else { return nil }
        return WorkPlace(server: String(value[..<slash]), series: String(value[value.index(after: slash)...]), season: season)
    }

    func covers(_ episode: Int?) -> Bool {
        guard let episodes else { return true }
        return episode.map(episodes.contains) ?? false
    }
}

/// One season of a series on one server. For a film or a loose video `series` is its item id and `season` nil.
public struct WorkPlace: Hashable, Sendable {
    public var server: String
    public var series: String
    public var season: Int?
    public init(server: String, series: String, season: Int?) {
        self.server = server; self.series = series; self.season = season
    }

    var whole: WorkPlace { WorkPlace(server: server, series: series, season: nil) }
    var key: WorkIndex.Key { WorkIndex.Key(namespace: .server, value: "\(server)/\(series)") }
}

/// What is known about something to be matched.
public struct WorkQuery: Hashable, Sendable {
    public let place: WorkPlace
    public let episode: Int?
    let isFilm: Bool
    /// Of the series or the film. An episode's own ids say nothing about the work.
    var ids: [String: String]
    /// The Bangumi subject the server gives for exactly this season.
    let seasonSubject: Int?
    let title: String
    let year: Int?

    /// nil for music, live TV, people, folders and collections.
    public init?(_ item: MediaItem) {
        let server = item.ref.serverId, id = item.ref.itemId
        guard !server.isEmpty else { return nil }
        switch item.kind {
        case .movie, .video, .musicVideo, .recording:
            guard !id.isEmpty else { return nil }
            self.init(place: WorkPlace(server: server, series: id, season: nil), episode: nil, isFilm: true,
                      ids: item.providerIds, title: item.title, year: item.year)
        case .series:
            guard !id.isEmpty else { return nil }
            self.init(place: WorkPlace(server: server, series: id, season: nil), episode: nil, isFilm: false,
                      ids: item.providerIds, title: item.title, year: item.year)
        case .episode:
            guard let series = item.seriesId, !series.isEmpty else {
                // A loose episode stands alone. Its ids name the episode, not a show.
                guard !id.isEmpty else { return nil }
                self.init(place: WorkPlace(server: server, series: id, season: nil), episode: nil, isFilm: true,
                          ids: [:], title: item.title, year: item.year)
                return
            }
            self.init(place: WorkPlace(server: server, series: series, season: item.parentIndex), episode: item.index,
                      isFilm: false, ids: item.seriesProviderIds ?? [:], title: item.seriesTitle ?? "", year: nil)
        case .season:
            guard let series = item.seriesId ?? item.parentId, !series.isEmpty else { return nil }
            self.init(place: WorkPlace(server: server, series: series, season: item.index), episode: nil, isFilm: false,
                      ids: item.seriesProviderIds ?? [:], seasonSubject: Self.subject(item.providerIds),
                      title: item.seriesTitle ?? "", year: nil)
        default:
            return nil
        }
    }

    /// nil when the record has no server identity: files, streams and rows of earlier versions.
    public init?(_ media: ViewingMedia) {
        guard let server = media.serverID, !server.isEmpty else { return nil }
        if media.kind == ItemKind.episode.rawValue, let series = media.seriesItemID, !series.isEmpty {
            self.init(place: WorkPlace(server: server, series: series, season: media.season), episode: media.episode,
                      isFilm: false, ids: media.seriesProviderIDs ?? [:], title: media.seriesTitle ?? "", year: nil)
        } else if let item = media.itemID, !item.isEmpty,
                  [.movie, .video, .musicVideo, .recording, .episode].contains(ItemKind(rawValue: media.kind)) {
            self.init(place: WorkPlace(server: server, series: item, season: nil), episode: nil, isFilm: true,
                      ids: media.kind == ItemKind.episode.rawValue ? [:] : media.providerIDs ?? [:],
                      title: media.title, year: media.year)
        } else {
            return nil
        }
    }

    init(place: WorkPlace, episode: Int?, isFilm: Bool, ids: [String: String], seasonSubject: Int? = nil,
         title: String, year: Int?) {
        self.place = place; self.episode = episode; self.isFilm = isFilm
        self.ids = ids.reduce(into: [:]) { out, pair in
            let value = pair.value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !value.isEmpty, value != "0" { out[pair.key.lowercased()] = value }
        }
        self.seasonSubject = seasonSubject; self.title = title; self.year = year
    }

    private static func subject(_ ids: [String: String]) -> Int? {
        ids.first { $0.key.lowercased() == "bangumi" }.flatMap { Int($0.value) }.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The subject the server names: of this season, of the film, or of the series when this is its first season.
    var subject: Int? { seasonSubject ?? (isFilm || place.season == 1 ? Self.subject(ids) : nil) }

    /// Ids that name the whole show or film, most reliable first.
    var externalKeys: [WorkIndex.Key] {
        let prefix = isFilm ? "movie/" : "tv/"
        return [(WorkAlias.Namespace.tmdb, prefix), (.tvdb, prefix), (.imdb, ""), (.anidb, "")].compactMap { space, prefix in
            ids[space.rawValue].map { WorkIndex.Key(namespace: space, value: prefix + $0) }
        }
    }

    /// Those whose season and episode numbers mean the same on every server.
    var linkKeys: [WorkIndex.Key] {
        isFilm || place.season != nil ? externalKeys.filter { $0.namespace == .tmdb || $0.namespace == .tvdb } : []
    }
}

public struct WorkMatch: Hashable, Sendable {
    public let work: WorkID
    /// nil for a work that is itself one season, or a film. 0: a special.
    public let season: Int?
    /// The number inside the work.
    public let episode: Int?
    public let origin: LinkOrigin
    /// The work's Bangumi subject.
    public let subject: Int?
    /// false: only a grouping key, nothing has been saved for it yet.
    public let isStored: Bool
}

/// Offline id tables plug in here. `episodes` and `offset` are in the query's own numbering.
public protocol WorkCrosswalk: Sendable {
    func entry(for query: WorkQuery) async -> CrosswalkEntry?
}

public struct CrosswalkEntry: Hashable, Sendable {
    public var subject: Int
    public var episodes: ClosedRange<Int>?
    public var offset: Int
    public init(subject: Int, episodes: ClosedRange<Int>? = nil, offset: Int = 0) {
        self.subject = subject; self.episodes = episodes; self.offset = offset
    }
}
