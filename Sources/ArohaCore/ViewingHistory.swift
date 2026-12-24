import CryptoKit
import Foundation

/// Snapshot of the catalog at play time. IDs are scoped to their source; never store stream URLs or credentials.
public struct ViewingMedia: Codable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let kind: String
    public let seriesID: String?
    public let seriesTitle: String?
    public let season: Int?
    public let episode: Int?
    public let genres: [String]
    public var duration: Double?

    // What names the item outside this Mac. Absent in records of earlier versions, and for files and streams.
    public let serverID: String?
    public let itemID: String?
    public let seriesItemID: String?
    /// Keys lower-cased.
    public let providerIDs: [String: String]?
    public let seriesProviderIDs: [String: String]?
    public let year: Int?

    public init(id: String, title: String, kind: String, seriesID: String? = nil, seriesTitle: String? = nil,
                season: Int? = nil, episode: Int? = nil, genres: [String] = [], duration: Double? = nil,
                serverID: String? = nil, itemID: String? = nil, seriesItemID: String? = nil,
                providerIDs: [String: String]? = nil, seriesProviderIDs: [String: String]? = nil, year: Int? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.seriesID = seriesID
        self.seriesTitle = seriesTitle
        self.season = season
        self.episode = episode
        self.genres = genres
        self.duration = duration
        self.serverID = serverID
        self.itemID = itemID
        self.seriesItemID = seriesItemID
        self.providerIDs = providerIDs
        self.seriesProviderIDs = seriesProviderIDs
        self.year = year
    }
}

public extension ViewingMedia {
    /// `userID`: the account's user on that server. The id is a digest and must never change: old records are found by it.
    static func library(_ item: MediaItem, userID: String) -> ViewingMedia {
        let server = item.ref.serverId
        return ViewingMedia(
            id: libraryID(server: server, user: userID, item: item.ref.itemId), title: label(item.title) ?? "媒体库影片",
            kind: item.kind.rawValue, seriesID: item.seriesId.map { libraryID(server: server, user: userID, item: $0) },
            seriesTitle: item.seriesTitle.flatMap(label), season: item.parentIndex, episode: item.index,
            genres: item.genres.compactMap(label), duration: item.runtime.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
            serverID: server, itemID: item.ref.itemId, seriesItemID: item.seriesId.flatMap { $0.isEmpty ? nil : $0 },
            providerIDs: identifiers(item.providerIds), seriesProviderIDs: identifiers(item.seriesProviderIds ?? [:]),
            year: item.year
        )
    }

    /// A file or stream that belongs to no server. The address itself is not kept.
    static func external(_ url: URL) -> ViewingMedia {
        if url.isFileURL {
            let file = url.standardizedFileURL
            return ViewingMedia(id: digest(["file", file.path]),
                                title: label(file.deletingPathExtension().lastPathComponent) ?? "本地影片",
                                kind: ItemKind.video.rawValue)
        }
        return ViewingMedia(id: digest(["stream", url.scheme ?? "", url.host ?? "", url.port.map(String.init) ?? "", url.path]),
                            title: "网络视频", kind: ItemKind.video.rawValue)
    }

    /// For sums: a file of one's own says in its name which episode it is. The record keeps the name, so that a better
    /// reading also reaches old records.
    internal func readingName() -> ViewingMedia {
        guard serverID == nil, kind == ItemKind.video.rawValue else { return self }
        let file = FileTitle.read(title)
        return ViewingMedia(id: id, title: file.isEpisode ? title : file.title,
                            kind: file.isEpisode ? ItemKind.episode.rawValue : kind, seriesTitle: file.isEpisode ? file.title : nil,
                            season: file.season, episode: file.episode, genres: genres, duration: duration, year: year)
    }

    internal static func libraryID(server: String, user: String, item: String) -> String {
        digest(["library", server, user, item])
    }

    internal static func digest(_ parts: [String]) -> String {
        Data(SHA256.hash(data: Data(parts.joined(separator: "\u{0}").utf8))).base64EncodedString()
    }

    /// Servers also file web pages under provider ids. Addresses are not kept.
    private static func identifiers(_ ids: [String: String]) -> [String: String]? {
        let kept = ids.reduce(into: [String: String]()) { out, pair in
            if !pair.value.isEmpty, !pair.value.contains("://") { out[pair.key.lowercased()] = pair.value }
        }
        return kept.isEmpty ? nil : kept
    }

    private static func label(_ value: String) -> String? {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("://"), !text.hasPrefix("/"), !text.hasPrefix("~/"),
              !text.contains("\\"), text.range(of: #"(?i)(bearer\s|(?:key|token|signature|password|auth)\s*=)"#,
                                               options: .regularExpression) == nil else { return nil }
        return text
    }
}

/// One uninterrupted span of playback. Positions are media seconds, wallSeconds excludes stalls and pauses.
/// Checkpoints are disjoint deltas within a session. Keep the same segment ID when retrying a write.
public struct ViewingSegment: Sendable {
    public let id: UUID
    public let profileID: String
    public let sessionID: UUID
    public let media: ViewingMedia
    public let start: Date
    public let end: Date
    public let wallSeconds: Double
    public let contentSeconds: Double
    public let startPosition: Double
    public let endPosition: Double
    public let speed: Double
    public let completed: Bool
    public let timeZone: TimeZone

    public init(id: UUID = UUID(), profileID: String = "local", sessionID: UUID, media: ViewingMedia,
                start: Date, end: Date, wallSeconds: Double, contentSeconds: Double,
                startPosition: Double, endPosition: Double, speed: Double, completed: Bool = false,
                timeZone: TimeZone = .current) {
        self.id = id
        self.profileID = profileID
        self.sessionID = sessionID
        self.media = media
        self.start = start
        self.end = end
        self.wallSeconds = wallSeconds
        self.contentSeconds = contentSeconds
        self.startPosition = startPosition
        self.endPosition = endPosition
        self.speed = speed
        self.completed = completed
        self.timeZone = timeZone
    }
}

public struct ViewingTime: Sendable, Equatable {
    public fileprivate(set) var wallSeconds = 0.0
    public fileprivate(set) var contentSeconds = 0.0

    fileprivate static func += (lhs: inout Self, rhs: Self) {
        lhs.wallSeconds += rhs.wallSeconds
        lhs.contentSeconds += rhs.contentSeconds
    }
}

public struct ViewingSessionSummary: Sendable {
    public let id: UUID
    public let mediaID: String
    public fileprivate(set) var start: Date
    public fileprivate(set) var end: Date
    public fileprivate(set) var time = ViewingTime()
    public fileprivate(set) var completed = false
}

public struct ViewingSummary: Sendable {
    public fileprivate(set) var total = ViewingTime()
    public fileprivate(set) var media: [String: ViewingMedia] = [:]
    public fileprivate(set) var byMediaID: [String: ViewingTime] = [:]
    public fileprivate(set) var bySeriesID: [String: ViewingTime] = [:]
    public fileprivate(set) var byKind: [String: ViewingTime] = [:]
    /// Each distinct genre gets the full time, so genre totals can overlap.
    public fileprivate(set) var byGenre: [String: ViewingTime] = [:]
    public fileprivate(set) var bySpeed: [Double: ViewingTime] = [:]
    public fileprivate(set) var byDay: [Int: ViewingTime] = [:] // YYYYMMDD
    public fileprivate(set) var byMonth: [Int: ViewingTime] = [:] // YYYYMM
    public fileprivate(set) var byWeekday: [Int: ViewingTime] = [:] // Sunday = 1
    public fileprivate(set) var byHour: [Int: ViewingTime] = [:] // 0...23
    public fileprivate(set) var sessions: [UUID: ViewingSessionSummary] = [:]
    /// By `WorkMatch.work`, across servers and rebuilt libraries. Records that belong to no work keep a key of their own.
    public fileprivate(set) var byWorkID: [String: ViewingTime] = [:]
    /// What each of `media` was matched to, by media id.
    public fileprivate(set) var matches: [String: WorkMatch] = [:]
    /// The works among `byWorkID` that have been saved.
    public fileprivate(set) var works: [String: Work] = [:]
    public var completedCount: Int { sessions.values.count(where: { $0.completed }) }
    public var longestSession: ViewingSessionSummary? { sessions.values.max { $0.time.wallSeconds < $1.time.wallSeconds } }
    public var peakHour: Int? {
        byHour.max {
            $0.value.wallSeconds == $1.value.wallSeconds ? $0.key > $1.key : $0.value.wallSeconds < $1.value.wallSeconds
        }?.key
    }
}

/// Independent of server credentials, the disposable cache and its purge operations.
public actor ViewingHistory {
    public static let shared = ViewingHistory()
    public enum HistoryError: Error { case invalidSegment, invalidRange, unsupportedVersion(Int) }

    private let fileURL: URL?
    private var database: SQLiteFile?

    public init(fileURL: URL? = nil) { self.fileURL = fileURL }

    private var location: URL { fileURL ?? ArohaPaths.appSupport.appendingPathComponent("viewing-history.sqlite") }

    private func connection() throws -> SQLiteFile {
        if let database { return database }
        do {
            // Stays at version 1: new fields go into the JSON snapshot, so earlier versions can still open the file.
            let db = try SQLiteFile(location, version: 1, create: Self.create)
            database = db
            return db
        } catch SQLiteFile.Failure.version(let found) {
            throw HistoryError.unsupportedVersion(found)
        }
    }

    public func save(_ segment: ViewingSegment) throws { try save([segment]) }

    public func save(_ segments: [ViewingSegment]) throws {
        guard !segments.isEmpty else { return }
        let db = try connection()
        try db.transaction {
            for s in segments {
                let values = [s.wallSeconds, s.contentSeconds, s.startPosition, s.endPosition, s.media.duration ?? 0]
                guard !s.profileID.isEmpty, !s.media.id.isEmpty, !s.profileID.contains("\0"),
                      s.start.timeIntervalSince1970.isFinite, s.end.timeIntervalSince1970.isFinite,
                      s.end >= s.start, s.speed.isFinite, s.speed > 0,
                      values.allSatisfy({ $0.isFinite && $0 >= 0 }),
                      s.start < s.end || (s.wallSeconds == 0 && s.contentSeconds == 0 && s.completed)
                else { throw HistoryError.invalidSegment }

                // An early checkpoint can precede the player's first known duration or the series' ids. A later one
                // fills what is missing and never replaces what is there.
                let snapshot = String(decoding: try JSONEncoder().encode(s.media), as: UTF8.self)
                try db.run("""
                    INSERT INTO sessions(profile, session, media) VALUES (?,?,?)
                    ON CONFLICT(profile, session) DO UPDATE SET media = json_patch(excluded.media, sessions.media)
                    WHERE EXISTS (SELECT 1 FROM json_each(excluded.media) new
                                  WHERE json_type(sessions.media, '$.' || new.key) IS NULL)
                    """, [.text(s.profileID), .text(s.sessionID.uuidString), .text(snapshot)])
                try db.run("""
                    INSERT INTO spans(profile, id, session, start, end, zone, wall, content, p0, p1, speed, completed)
                    VALUES (?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(profile, id) DO NOTHING
                    """, [.text(s.profileID), .text(s.id.uuidString), .text(s.sessionID.uuidString),
                          .number(s.start.timeIntervalSince1970), .number(s.end.timeIntervalSince1970),
                          .text(s.timeZone.identifier), .number(s.wallSeconds), .number(s.contentSeconds),
                          .number(s.startPosition), .number(s.endPosition), .number(s.speed), .number(s.completed ? 1 : 0)])
            }
        }
    }

    /// By default keep the local clock at viewing time. Pass a time zone to regroup all trips into that zone.
    /// `works` decides what counts as one work; without it only the ids in the records do.
    public func summary(year: Int, profileID: String = "local", timeZone: TimeZone? = nil,
                        hours: Set<Int>? = nil, works: WorkIndex = .empty) throws -> ViewingSummary {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard (1...9998).contains(year), let start = utc.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = utc.date(byAdding: .year, value: 1, to: start) else { throw HistoryError.invalidRange }
        // Widen the SQL window, then filter civil years in the viewer's clock at each hour.
        return try aggregate(start.addingTimeInterval(-86400), end.addingTimeInterval(86400),
                             year: year, profile: profileID, zone: timeZone, hours: hours, works: works)
    }

    /// An absolute [from, to) interval, optionally filtered to local hours (0...23).
    public func summary(from: Date, to: Date, profileID: String = "local", timeZone: TimeZone? = nil,
                        hours: Set<Int>? = nil, works: WorkIndex = .empty) throws -> ViewingSummary {
        try aggregate(from, to, year: nil, profile: profileID, zone: timeZone, hours: hours, works: works)
    }

    /// When the earliest record began, nil without any.
    public func firstDate(profileID: String = "local") throws -> Date? {
        var first: Date?
        try connection().run("SELECT start FROM spans WHERE profile = ? ORDER BY end LIMIT 1", [.text(profileID)]) { first = $0.date(0) }
        return first
    }
}

// MARK: - Records of earlier versions

extension ViewingHistory {
    /// A record without a server identity, by the digests it was saved under.
    struct Unidentified: Hashable, Sendable {
        let id: String
        /// Of an episode.
        let seriesID: String?
        /// When the session was watched to its end, if it was.
        let finished: Date?
        let seen: Date
        /// Certainly of a server. A loose video could as well be a file or a stream, also a new one.
        let isFromLibrary: Bool
    }

    /// Files and streams are among them: earlier versions did not tell them from a server's loose videos.
    func unidentified() throws -> [Unidentified] {
        try unidentifiedRows().compactMap { row in
            guard let kind = ItemKind(rawValue: row.media.kind),
                  [.episode, .movie, .video, .musicVideo, .recording].contains(kind) else { return nil }
            return Unidentified(id: row.media.id, seriesID: row.media.seriesID, finished: row.finished,
                                seen: row.seen, isFromLibrary: kind != .video)
        }
    }

    /// Fills in what old records lack, found by digest, so never by guess. `items` are library items as they would be
    /// recorded today; `series` are the shows themselves, for records whose episode is gone. All or nothing, and what a
    /// record already says stays. Records of the media ids in `leaving` are not touched.
    func identify(items: [String: ViewingMedia], series: [String: ViewingMedia], leaving: Set<String> = []) throws {
        let encoder = JSONEncoder()
        var patches: [(profile: String, session: String, identity: String)] = []
        for row in try unidentifiedRows() where !leaving.contains(row.media.id) {
            let identity: Identity
            if let item = items[row.media.id] {
                identity = Identity(serverID: item.serverID, itemID: item.itemID, seriesItemID: item.seriesItemID,
                                    providerIDs: item.providerIDs, seriesProviderIDs: item.seriesProviderIDs, year: item.year)
            } else if let show = row.media.seriesID.flatMap({ series[$0] }) {
                identity = Identity(serverID: show.serverID, seriesItemID: show.itemID, seriesProviderIDs: show.providerIDs)
            } else { continue }
            patches.append((row.profile, row.session, String(decoding: try encoder.encode(identity), as: UTF8.self)))
        }
        guard !patches.isEmpty else { return }
        let db = try connection()
        let copy = Self.backupURL(of: location)
        if !FileManager.default.fileExists(atPath: copy.path) { try db.backup(to: copy) }
        try db.transaction {
            for patch in patches {
                try db.run("UPDATE sessions SET media = json_patch(?, media) WHERE profile = ? AND session = ?",
                           [.text(patch.identity), .text(patch.profile), .text(patch.session)])
            }
        }
    }

    /// The history as it was before the first backfill.
    static func backupURL(of file: URL) -> URL {
        file.deletingPathExtension().appendingPathExtension("before-works").appendingPathExtension(file.pathExtension)
    }

    /// Sessions that were watched to the end and have a server identity, oldest first, with the time of that.
    func finished() throws -> [(media: ViewingMedia, date: Date)] {
        var sessions: [(media: ViewingMedia, date: Date)] = []
        try connection().run("""
            SELECT m.media, max(s.end) FROM sessions m JOIN spans s ON s.profile = m.profile AND s.session = m.session
            WHERE m.profile = 'local' AND s.completed != 0 AND json_extract(m.media, '$.serverID') IS NOT NULL
            GROUP BY m.session ORDER BY max(s.end)
            """) { row in
            sessions.append((try Self.media(row.text(0)), Date(timeIntervalSince1970: row.number(1))))
        }
        return sessions
    }

    private struct Identity: Encodable {
        var serverID: String?
        var itemID: String?
        var seriesItemID: String?
        var providerIDs: [String: String]?
        var seriesProviderIDs: [String: String]?
        var year: Int?
    }

    private typealias Row = (profile: String, session: String, media: ViewingMedia, finished: Date?, seen: Date)

    private func unidentifiedRows() throws -> [Row] {
        var rows: [Row] = []
        try connection().run("""
            SELECT m.profile, m.session, m.media, f.finished, f.seen FROM sessions m
            JOIN (SELECT s.profile, s.session, max(s.end) AS seen,
                         max(CASE WHEN s.profile = 'local' AND s.completed != 0 THEN s.end END) AS finished
                  FROM spans s GROUP BY s.profile, s.session) f
              ON f.profile = m.profile AND f.session = m.session
            WHERE json_extract(m.media, '$.serverID') IS NULL ORDER BY m.profile, m.session
            """) { row in
            guard let profile = row.text(0), let session = row.text(1), let seen = row.date(4)
            else { throw HistoryError.invalidSegment }
            rows.append((profile, session, try Self.media(row.text(2)), row.date(3), seen))
        }
        return rows
    }
}

private extension ViewingHistory {
    static func create(_ db: SQLiteFile) throws {
        try db.run("""
            CREATE TABLE IF NOT EXISTS sessions (
                profile TEXT NOT NULL, session TEXT NOT NULL, media TEXT NOT NULL,
                PRIMARY KEY(profile, session)
            ) WITHOUT ROWID
            """)
        try db.run("""
            CREATE TABLE IF NOT EXISTS spans (
                profile TEXT NOT NULL, id TEXT NOT NULL, session TEXT NOT NULL,
                start REAL NOT NULL, end REAL NOT NULL, zone TEXT NOT NULL,
                wall REAL NOT NULL, content REAL NOT NULL, p0 REAL NOT NULL, p1 REAL NOT NULL,
                speed REAL NOT NULL, completed INTEGER NOT NULL,
                PRIMARY KEY(profile, id), FOREIGN KEY(profile, session) REFERENCES sessions(profile, session)
            )
            """)
        try db.run("CREATE INDEX IF NOT EXISTS spans_by_date ON spans(profile, end)")
    }

    static func media(_ snapshot: String?) throws -> ViewingMedia {
        guard let snapshot else { throw HistoryError.invalidSegment }
        return try JSONDecoder().decode(ViewingMedia.self, from: Data(snapshot.utf8))
    }

    func aggregate(_ from: Date, _ to: Date, year: Int?, profile: String, zone: TimeZone?,
                   hours: Set<Int>?, works: WorkIndex) throws -> ViewingSummary {
        guard from < to, !profile.isEmpty, !profile.contains("\0"), hours?.allSatisfy({ (0...23).contains($0) }) != false
        else { throw HistoryError.invalidRange }
        var summary = ViewingSummary()
        var calendar = Calendar(identifier: .gregorian)
        var previous: (id: UUID, media: ViewingMedia)?
        var zoneName = ""
        let db = try connection()
        try db.run("""
            SELECT s.session, s.start, s.end, s.zone, s.wall, s.content, s.speed, s.completed, m.media
            FROM spans s JOIN sessions m ON s.profile = m.profile AND s.session = m.session
            WHERE s.profile = ? AND s.end >= ? AND s.start < ? ORDER BY s.end
            """, [.text(profile), .number(from.timeIntervalSince1970), .number(to.timeIntervalSince1970)]) { row in
            guard let id = row.text(0).flatMap(UUID.init(uuidString:)), let name = row.text(3)
            else { throw HistoryError.invalidSegment }
            if previous?.id != id { previous = (id, try Self.media(row.text(8)).readingName()) }
            guard let media = previous?.media else { throw HistoryError.invalidSegment }
            if zoneName != name {
                zoneName = name
                calendar.timeZone = zone ?? TimeZone(identifier: zoneName) ?? .gmt
            }
            let start = Date(timeIntervalSince1970: row.number(1))
            let end = Date(timeIntervalSince1970: row.number(2))
            var cursor = max(from, start)
            let limit = min(to, end)
            // Calendar boundaries handle DST gaps and the repeated local hour. Allocate only played time.
            while cursor < limit {
                guard let hourEnd = calendar.dateInterval(of: .hour, for: cursor)?.end, hourEnd > cursor
                else { throw HistoryError.invalidRange }
                let until = min(limit, hourEnd)
                let parts = calendar.dateComponents([.year, .month, .day, .weekday, .hour], from: cursor)
                guard let y = parts.year, let m = parts.month, let day = parts.day, let weekday = parts.weekday,
                      let hour = parts.hour else { throw HistoryError.invalidRange }
                if (year == nil || y == year), hours?.contains(hour) != false {
                    let fraction = until.timeIntervalSince(cursor) / end.timeIntervalSince(start)
                    let time = ViewingTime(wallSeconds: row.number(4) * fraction, contentSeconds: row.number(5) * fraction)
                    let month = y * 100 + m
                    summary.total += time
                    summary.byMediaID[media.id, default: .init()] += time
                    summary.byKind[media.kind, default: .init()] += time
                    if let series = media.seriesID { summary.bySeriesID[series, default: .init()] += time }
                    for genre in Set(media.genres) { summary.byGenre[genre, default: .init()] += time }
                    summary.bySpeed[row.number(6), default: .init()] += time
                    summary.byMonth[month, default: .init()] += time
                    summary.byDay[month * 100 + day, default: .init()] += time
                    summary.byWeekday[weekday, default: .init()] += time
                    summary.byHour[hour, default: .init()] += time
                    summary.record(id: id, media: media, start: cursor, end: until, time: time)
                }
                cursor = until
            }
            // Completion belongs to the instant it happened, including a standalone EOF checkpoint.
            if row.number(7) != 0, end < to, year == nil || calendar.component(.year, from: end) == year,
               hours?.contains(calendar.component(.hour, from: end)) != false {
                summary.record(id: id, media: media, start: end, end: end, time: .init())
                summary.sessions[id]?.completed = true
            }
        }
        for (id, media) in summary.media {
            let match = works.resolve(media)
            summary.matches[id] = match
            summary.byWorkID[match.work.rawValue, default: .init()] += summary.byMediaID[id] ?? .init()
            if let work = works.work(match.work) { summary.works[match.work.rawValue] = work }
        }
        return summary
    }
}

private extension ViewingSummary {
    mutating func record(id: UUID, media item: ViewingMedia, start: Date, end: Date, time: ViewingTime) {
        media[item.id] = item
        var session = sessions[id] ?? ViewingSessionSummary(id: id, mediaID: item.id, start: start, end: end)
        session.start = min(session.start, start)
        session.end = max(session.end, end)
        session.time += time
        sessions[id] = session
    }
}
