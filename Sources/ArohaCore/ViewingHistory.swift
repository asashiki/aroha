import Darwin
import Foundation
import SQLite3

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

    public init(id: String, title: String, kind: String, seriesID: String? = nil, seriesTitle: String? = nil,
                season: Int? = nil, episode: Int? = nil, genres: [String] = [], duration: Double? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.seriesID = seriesID
        self.seriesTitle = seriesTitle
        self.season = season
        self.episode = episode
        self.genres = genres
        self.duration = duration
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
    public enum HistoryError: Error { case invalidSegment, invalidRange, unsupportedVersion(Int), sqlite(Int32) }

    private let fileURL: URL?
    private var database: Database?

    public init(fileURL: URL? = nil) { self.fileURL = fileURL }

    private func connection() throws -> Database {
        if let database { return database }
        let url = fileURL ?? ArohaPaths.appSupport.appendingPathComponent("viewing-history.sqlite")
        let db = try Database(url)
        database = db
        return db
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

                // An early checkpoint can precede the player's first known duration.
                let snapshot = String(decoding: try JSONEncoder().encode(s.media), as: UTF8.self)
                try db.run("""
                    INSERT INTO sessions(profile, session, media) VALUES (?,?,?)
                    ON CONFLICT(profile, session) DO UPDATE SET media = excluded.media
                    WHERE json_extract(sessions.media, '$.duration') IS NULL
                      AND json_extract(excluded.media, '$.duration') IS NOT NULL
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
    public func summary(year: Int, profileID: String = "local", timeZone: TimeZone? = nil,
                        hours: Set<Int>? = nil) throws -> ViewingSummary {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard (1...9998).contains(year), let start = utc.date(from: DateComponents(year: year, month: 1, day: 1)),
              let end = utc.date(byAdding: .year, value: 1, to: start) else { throw HistoryError.invalidRange }
        // Widen the SQL window, then filter civil years in the viewer's clock at each hour.
        return try aggregate(start.addingTimeInterval(-86400), end.addingTimeInterval(86400),
                             year: year, profile: profileID, zone: timeZone, hours: hours)
    }

    /// An absolute [from, to) interval, optionally filtered to local hours (0...23).
    public func summary(from: Date, to: Date, profileID: String = "local", timeZone: TimeZone? = nil,
                        hours: Set<Int>? = nil) throws -> ViewingSummary {
        try aggregate(from, to, year: nil, profile: profileID, zone: timeZone, hours: hours)
    }
}

private extension ViewingHistory {
    func aggregate(_ from: Date, _ to: Date, year: Int?, profile: String, zone: TimeZone?,
                   hours: Set<Int>?) throws -> ViewingSummary {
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
            func text(_ index: Int32) -> String { String(cString: sqlite3_column_text(row, index)) }
            func number(_ index: Int32) -> Double { sqlite3_column_double(row, index) }
            guard let id = UUID(uuidString: text(0)) else { throw HistoryError.invalidSegment }
            if previous?.id != id {
                previous = (id, try JSONDecoder().decode(ViewingMedia.self, from: Data(text(8).utf8)))
            }
            guard let media = previous?.media else { throw HistoryError.invalidSegment }
            if zoneName != text(3) {
                zoneName = text(3)
                calendar.timeZone = zone ?? TimeZone(identifier: zoneName) ?? .gmt
            }
            let start = Date(timeIntervalSince1970: number(1))
            let end = Date(timeIntervalSince1970: number(2))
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
                    let time = ViewingTime(wallSeconds: number(4) * fraction, contentSeconds: number(5) * fraction)
                    let month = y * 100 + m
                    summary.total += time
                    summary.byMediaID[media.id, default: .init()] += time
                    summary.byKind[media.kind, default: .init()] += time
                    if let series = media.seriesID { summary.bySeriesID[series, default: .init()] += time }
                    for genre in Set(media.genres) { summary.byGenre[genre, default: .init()] += time }
                    summary.bySpeed[number(6), default: .init()] += time
                    summary.byMonth[month, default: .init()] += time
                    summary.byDay[month * 100 + day, default: .init()] += time
                    summary.byWeekday[weekday, default: .init()] += time
                    summary.byHour[hour, default: .init()] += time
                    summary.record(id: id, media: media, start: cursor, end: until, time: time)
                }
                cursor = until
            }
            // Completion belongs to the instant it happened, including a standalone EOF checkpoint.
            if number(7) != 0, end < to, year == nil || calendar.component(.year, from: end) == year,
               hours?.contains(calendar.component(.hour, from: end)) != false {
                summary.record(id: id, media: media, start: end, end: end, time: .init())
                summary.sessions[id]?.completed = true
            }
        }
        return summary
    }

    /// Kept private to the actor. SQLite work runs serially; no suspension point within a transaction.
    final class Database {
        enum Value { case text(String), number(Double) }
        let db: OpaquePointer

        init(_ url: URL) throws {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            // macOS aliases /var and /tmp. Resolve only the directory and reject a symlink at the file.
            guard let directory = realpath(url.deletingLastPathComponent().path, nil) else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            defer { free(directory) }
            let path = String(cString: directory) + "/" + url.lastPathComponent
            let descriptor = Darwin.open(path, O_CREAT | O_EXCL | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
            if descriptor >= 0 {
                Darwin.close(descriptor)
            } else if errno != EEXIST {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            guard fchmodat(AT_FDCWD, path, 0o600, AT_SYMLINK_NOFOLLOW) == 0 else {
                throw POSIXError(.init(rawValue: errno) ?? .EIO)
            }
            var handle: OpaquePointer?
            let status = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_NOFOLLOW, nil)
            guard status == SQLITE_OK, let handle else { sqlite3_close_v2(handle); throw HistoryError.sqlite(status) }
            db = handle
            sqlite3_busy_timeout(db, 2500)
            try run("PRAGMA foreign_keys = ON")
            var version = 0
            try run("PRAGMA user_version") { version = Int(sqlite3_column_int($0, 0)) }
            guard version == 0 || version == 1 else { throw HistoryError.unsupportedVersion(version) }
            try run("PRAGMA journal_mode = WAL")
            try run("PRAGMA synchronous = FULL")
            if version == 0 {
                try transaction {
                    try run("""
                        CREATE TABLE IF NOT EXISTS sessions (
                            profile TEXT NOT NULL, session TEXT NOT NULL, media TEXT NOT NULL,
                            PRIMARY KEY(profile, session)
                        ) WITHOUT ROWID
                        """)
                    try run("""
                        CREATE TABLE IF NOT EXISTS spans (
                            profile TEXT NOT NULL, id TEXT NOT NULL, session TEXT NOT NULL,
                            start REAL NOT NULL, end REAL NOT NULL, zone TEXT NOT NULL,
                            wall REAL NOT NULL, content REAL NOT NULL, p0 REAL NOT NULL, p1 REAL NOT NULL,
                            speed REAL NOT NULL, completed INTEGER NOT NULL,
                            PRIMARY KEY(profile, id), FOREIGN KEY(profile, session) REFERENCES sessions(profile, session)
                        )
                        """)
                    try run("CREATE INDEX IF NOT EXISTS spans_by_date ON spans(profile, end)")
                    try run("PRAGMA user_version = 1")
                }
            }
        }

        deinit { sqlite3_close_v2(db) }

        func transaction(_ work: () throws -> Void) throws {
            try run("BEGIN IMMEDIATE")
            do { try work(); try run("COMMIT") }
            catch { try? run("ROLLBACK"); throw error }
        }

        func run(_ sql: String, _ values: [Value] = [], row: (OpaquePointer) throws -> Void = { _ in }) throws {
            var statement: OpaquePointer?
            let rc = sqlite3_prepare_v2(db, sql, -1, &statement, nil)
            guard rc == SQLITE_OK, let statement else { throw HistoryError.sqlite(rc) }
            defer { sqlite3_finalize(statement) }
            for (offset, value) in values.enumerated() {
                let index = Int32(offset + 1)
                let code: Int32
                switch value {
                case .text(let text):
                    code = sqlite3_bind_text(statement, index, text, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
                case .number(let number):
                    code = sqlite3_bind_double(statement, index, number)
                }
                guard code == SQLITE_OK else { throw HistoryError.sqlite(code) }
            }
            while true {
                let result = sqlite3_step(statement)
                switch result {
                case SQLITE_ROW: try row(statement)
                case SQLITE_DONE: return
                default: throw HistoryError.sqlite(result)
                }
            }
        }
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
