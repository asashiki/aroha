import CryptoKit
import Foundation
import SQLite3
import Testing
@testable import ArohaCore

// MARK: Files of earlier versions

private struct Files {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-upgrade-\(UUID().uuidString)")
    var history: URL { folder.appendingPathComponent("history.sqlite") }
    var works: URL { folder.appendingPathComponent("works.sqlite") }
    var backup: URL { ViewingHistory.backupURL(of: history) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

/// The formula of earlier versions, written out again on purpose.
private func oldDigest(_ parts: String...) -> String {
    Data(SHA256.hash(data: Data(parts.joined(separator: "\0").utf8))).base64EncodedString()
}

private func execute(_ file: URL, _ sql: String) throws {
    var db: OpaquePointer?
    try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    try #require(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
}

private func column(_ file: URL, _ sql: String) throws -> [String] {
    var db: OpaquePointer?, statement: OpaquePointer?
    try #require(sqlite3_open(file.path, &db) == SQLITE_OK)
    defer { sqlite3_close(db) }
    try #require(sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK)
    defer { sqlite3_finalize(statement) }
    var values: [String] = []
    while sqlite3_step(statement) == SQLITE_ROW { values.append(String(cString: sqlite3_column_text(statement, 0))) }
    return values
}

private func snapshots(_ file: URL) throws -> [String] { try column(file, "SELECT media FROM sessions ORDER BY session") }

private func records(_ file: URL) throws -> [ViewingMedia] {
    try snapshots(file).map { try JSONDecoder().decode(ViewingMedia.self, from: Data($0.utf8)) }
}

/// What version 1 stored: digests, titles and numbers, nothing that names the item.
private func oldEpisode(_ item: String, show: String, _ season: Int, _ number: Int, title: String = "旅",
                        server: String = "srv") throws -> String {
    try json(["id": oldDigest("library", server, "u", item), "title": "旧标题", "kind": "episode",
              "seriesID": oldDigest("library", server, "u", show), "seriesTitle": title, "season": season,
              "episode": number, "genres": ["动画"], "duration": 1440])
}

private func json(_ object: [String: Any]) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: object, options: .sortedKeys), as: UTF8.self)
}

private let noon = Date(timeIntervalSince1970: 1_790_856_000) // 2026-10-01 12:00 UTC

/// A version-1 file with one session of 60 seconds per row, in the order given, the day before `noon`.
private func writeVersionOne(_ file: URL, _ rows: [(media: String, completed: Bool)]) throws {
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try execute(file, """
        CREATE TABLE sessions (profile TEXT NOT NULL, session TEXT NOT NULL, media TEXT NOT NULL,
            PRIMARY KEY(profile, session)) WITHOUT ROWID;
        CREATE TABLE spans (profile TEXT NOT NULL, id TEXT NOT NULL, session TEXT NOT NULL,
            start REAL NOT NULL, end REAL NOT NULL, zone TEXT NOT NULL,
            wall REAL NOT NULL, content REAL NOT NULL, p0 REAL NOT NULL, p1 REAL NOT NULL,
            speed REAL NOT NULL, completed INTEGER NOT NULL,
            PRIMARY KEY(profile, id), FOREIGN KEY(profile, session) REFERENCES sessions(profile, session));
        CREATE INDEX spans_by_date ON spans(profile, end);
        PRAGMA user_version = 1;
        """)
    for (i, row) in rows.enumerated() {
        try addVersionOne(file, i, row.media, completed: row.completed, at: noon.addingTimeInterval(Double(i) * 100 - 86400))
    }
}

private func addVersionOne(_ file: URL, _ i: Int, _ media: String, completed: Bool, at date: Date) throws {
    let session = sessionID(i), start = date.timeIntervalSince1970
    try execute(file, """
        INSERT INTO sessions VALUES ('local', '\(session)', '\(media)');
        INSERT INTO spans VALUES ('local', '\(UUID().uuidString)', '\(session)', \(start), \(start + 60), 'GMT',
                                  60, 60, 0, 60, 1, \(completed ? 1 : 0));
        """)
}

private func sessionID(_ i: Int) -> String { "00000000-0000-0000-0000-00000000000\(i)" }

// MARK: Libraries

private final class Requests: @unchecked Sendable {
    private let lock = NSLock()
    private var number = 0
    var count: Int { lock.withLock { number } }
    func add() { lock.withLock { number += 1 } }
}

private struct FakeServer: MediaServerClient {
    let account: ServerAccount
    var shows: [MediaItem] = []
    var films: [MediaItem] = []
    /// By show. A show without an entry can't be read.
    var episodes: [String: [MediaItem]] = [:]
    var isDown = false
    let lists = Requests()

    init(_ id: String = "srv") {
        account = ServerAccount(id: id, kind: .emby, name: id, url: "https://\(id).invalid", userId: "u", userName: nil, tokenRef: nil)
    }

    func libraries() async throws -> [Library] {
        if isDown { throw MediaServerError.network("offline") }
        return [Library(serverId: account.id, itemId: "tv", name: "TV", collectionType: "tvshows", imageTag: nil),
                Library(serverId: account.id, itemId: "films", name: "Films", collectionType: "movies", imageTag: nil)]
    }
    func items(_ query: ItemQuery) async throws -> ItemPage {
        lists.add()
        let all = query.kinds == [.series] ? shows : query.kinds == [.movie] ? films : []
        // Small pages, so that paging is exercised.
        return ItemPage(items: Array(all.dropFirst(query.start).prefix(1)), total: all.count)
    }
    func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] {
        guard let list = episodes[seriesId] else { throw MediaServerError.network("offline") }
        return list
    }
    func homeSections() async throws -> [HomeSection] { [] }
    func item(_ id: String) async throws -> MediaItem { throw MediaServerError.http(404, nil) }
    func children(of id: String) async throws -> [MediaItem] { [] }
    func seasons(seriesId: String) async throws -> [MediaItem] { [] }
    func nextUp(seriesId: String?) async throws -> [MediaItem] { [] }
    func similar(to id: String) async throws -> [MediaItem] { [] }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func genres(parentId: String?) async throws -> [String] { [] }
    func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? { nil }
    func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }
    func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource {
        throw MediaServerError.unsupported("")
    }
    func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
    func setPlayed(_ itemId: String, _ played: Bool) async throws { Issue.record("an upgrade must not write to a server") }
    func setFavorite(_ itemId: String, _ favorite: Bool) async throws { Issue.record("an upgrade must not write to a server") }
}

private func show(_ id: String, server: String = "srv", title: String = "旅", ids: [String: String]) -> MediaItem {
    var item = MediaItem(ref: ItemRef(serverId: server, itemId: id), kind: .series, title: title)
    item.providerIds = ids
    return item
}

private func episode(_ id: String, server: String = "srv", of show: String, _ season: Int, _ number: Int,
                     title: String = "旅", ids: [String: String]? = nil,
                     user: UserState = UserState(played: true, playCount: 1)) -> MediaItem {
    var item = MediaItem(ref: ItemRef(serverId: server, itemId: id), kind: .episode, title: "新标题")
    item.seriesId = show
    item.seriesTitle = title
    item.parentIndex = season
    item.index = number
    item.seriesProviderIds = ids
    item.user = user
    return item
}

private func played(_ media: ViewingMedia, minute: Int) -> ViewingSegment {
    let start = noon.addingTimeInterval(Double(minute) * 60)
    return ViewingSegment(sessionID: UUID(), media: media, start: start, end: start.addingTimeInterval(30), wallSeconds: 30,
                          contentSeconds: 30, startPosition: 0, endPosition: 30, speed: 1, timeZone: .gmt)
}

// MARK: Old records

@Test func upgradeFillsVersionOneRecordsAndLosesNothing() async throws {
    let files = Files()
    defer { files.remove() }
    let film = try json(["id": oldDigest("library", "srv", "u", "film"), "title": "旧片", "kind": "movie", "genres": []])
    let file = try json(["id": oldDigest("file", "/Movies/a.mkv"), "title": "a", "kind": "video", "genres": []])
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true),
                                        (try oldEpisode("e2", show: "show", 1, 2), false), (film, false), (file, false)])
    let before = try snapshots(files.history)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    let old = try await history.summary(year: 2026)

    var server = FakeServer()
    server.shows = [show("other", ids: ["tmdb": "9"]), show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1), episode("e2", of: "show", 1, 2)]]
    var movie = MediaItem(ref: ItemRef(serverId: "srv", itemId: "film"), kind: .movie, title: "新片名")
    movie.providerIds = ["tmdb": "7"]
    movie.year = 2020
    server.films = [movie]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)

    let filled = try records(files.history)
    #expect(filled.map(\.serverID) == ["srv", "srv", "srv", nil])
    #expect(filled.map(\.itemID) == ["e1", "e2", "film", nil])
    #expect(filled[0].seriesItemID == "show" && filled[0].seriesProviderIDs == ["tmdb": "1"])
    #expect(filled[2].providerIDs == ["tmdb": "7"] && filled[2].year == 2020)
    // Only what was missing.
    #expect(filled[0].title == "旧标题" && filled[0].duration == 1440 && filled[0].genres == ["动画"])
    let untouched = try JSONDecoder().decode(ViewingMedia.self, from: Data(file.utf8))
    #expect(filled[3] == untouched)

    let new = try await history.summary(year: 2026, works: store.index)
    #expect(new.total == old.total && new.total.wallSeconds == 240)
    #expect(new.sessions.count == 4 && old.sessions.count == 4)
    #expect(new.completedCount == 1 && old.completedCount == 1)
    #expect(new.byMediaID == old.byMediaID && new.bySeriesID == old.bySeriesID)
    // A finished session counts as watched, an unfinished one does not.
    let season = WorkPlace(server: "srv", series: "show", season: 1)
    #expect(store.isWatched(at: season, episode: 1) == true)
    #expect(store.isWatched(at: season, episode: 2) == nil)

    // Earlier versions can still open the file, and the old state is kept next to it.
    #expect(try column(files.history, "PRAGMA user_version") == ["1"])
    #expect(try snapshots(files.backup) == before)
    let mode = try FileManager.default.attributesOfItem(atPath: files.backup.path)[.posixPermissions] as? NSNumber
    #expect(mode?.intValue == 0o600)
}

@Test func upgradeRunsOnceAndDoesNotKeepListingForFiles() async throws {
    let files = Files()
    defer { files.remove() }
    let file = try json(["id": oldDigest("file", "/Movies/a.mkv"), "title": "a", "kind": "video", "genres": []])
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true), (file, false)])
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1)]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    let filled = try snapshots(files.history), lists = server.lists.count
    #expect(lists > 0)

    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon.addingTimeInterval(3600))
    #expect(server.lists.count == lists)
    #expect(try snapshots(files.history) == filled)
    // Later it may look again. There is still nothing to change.
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon.addingTimeInterval(8 * 86400))
    #expect(server.lists.count > lists)
    #expect(try snapshots(files.history) == filled)
}

@Test func upgradeKeepsTheSeriesOfAnEpisodeThatIsGone() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("gone", show: "show", 1, 3), true)])
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1)]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)

    let record = try #require(try records(files.history).first)
    #expect(record.serverID == "srv" && record.seriesItemID == "show" && record.seriesProviderIDs == ["tmdb": "1"])
    #expect(record.itemID == nil && record.providerIDs == nil)
    let summary = try await history.summary(year: 2026, works: store.index)
    #expect(summary.matches[record.id]?.work == store.match(server.shows[0])?.work)
    #expect(store.isWatched(at: WorkPlace(server: "srv", series: "show", season: 1), episode: 3) == true)
}

@Test func upgradeRespectsWhatWasTakenBackOnTheServer() async throws {
    let files = Files()
    defer { files.remove() }
    // Finished once each, the first one twice. "gone" is not in the library any more.
    let rows = [("back", 1), ("replay", 2), ("counted", 3), ("gone", 4), ("back", 1)]
    try writeVersionOne(files.history, try rows.map { (try oldEpisode($0.0, show: "show", 1, $0.1), true) })
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    let back = episode("back", of: "show", 1, 1, user: UserState())
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [back, episode("replay", of: "show", 1, 2, user: UserState(position: 300)),
                                episode("counted", of: "show", 1, 3, user: UserState(playCount: 1))]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)

    let season = WorkPlace(server: "srv", series: "show", season: 1)
    #expect((1...4).map { store.isWatched(at: season, episode: $0) } == [false, true, true, true])
    // The rows have their identity now, so the next launch reads them as ordinary finished sessions.
    let reopened = WorkStore(fileURL: files.works)
    await HistoryUpgrade.run(clients: [server], history: history, store: reopened, now: noon.addingTimeInterval(8 * 86400))
    #expect((1...4).map { reopened.isWatched(at: season, episode: $0) } == [false, true, true, true])
    #expect(!reopened.state(of: back, server: back.user).played)
    // The time was spent all the same.
    let summary = try await history.summary(year: 2026, works: reopened.index)
    #expect(summary.completedCount == 5 && summary.total.wallSeconds == 300)

    reopened.recordFinished(back, at: noon.addingTimeInterval(9 * 86400))
    #expect(reopened.isWatched(at: season, episode: 1) == true)
}

@Test func upgradeInterruptedStillKnowsWhatWasTakenBack() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("back", show: "show", 1, 1), true),
                                        (try oldEpisode("kept", show: "show", 1, 2), true)])
    try execute(files.history, """
        CREATE TRIGGER broken BEFORE UPDATE ON sessions BEGIN SELECT RAISE(ABORT, 'disk trouble'); END
        """)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("back", of: "show", 1, 1, user: UserState()), episode("kept", of: "show", 1, 2)]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    // The mark is there before the row is rewritten, never the other way round.
    let season = WorkPlace(server: "srv", series: "show", season: 1)
    #expect(try records(files.history)[0].serverID == nil)
    #expect(store.isWatched(at: season, episode: 1) == false)

    try execute(files.history, "DROP TRIGGER broken")
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon.addingTimeInterval(60))
    #expect(try records(files.history)[0].serverID == "srv")
    #expect(store.isWatched(at: season, episode: 1) == false)
}

/// Ten finished episodes on one server that has no trace of a play for the first `silent`. Returns those that end up
/// unwatched; the others must be watched.
private func unwatchedAfterUpgrade(silent: Int) async throws -> [Int] {
    let files = Files()
    defer { files.remove() }
    let rows: [(media: String, completed: Bool)] = try (1...10).map { (try oldEpisode("e\($0)", show: "show", 1, $0), true) }
    try writeVersionOne(files.history, rows)
    let store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": (1...10).map { number in
        number <= silent ? episode("e\(number)", of: "show", 1, number, user: UserState()) : episode("e\(number)", of: "show", 1, number)
    }]
    await HistoryUpgrade.run(clients: [server], history: ViewingHistory(fileURL: files.history), store: store, now: noon)
    let season = WorkPlace(server: "srv", series: "show", season: 1)
    let watched = (1...10).filter { store.isWatched(at: season, episode: $0) == true }
    let unwatched = (1...10).filter { store.isWatched(at: season, episode: $0) == false }
    #expect(watched.count + unwatched.count == 10)
    return unwatched
}

@Test func upgradeTellsATakenBackEpisodeFromALostHistory() async throws {
    let one = try await unwatchedAfterUpgrade(silent: 1)
    #expect(one == [1])
    let half = try await unwatchedAfterUpgrade(silent: 5)
    #expect(half == [1, 2, 3, 4, 5])
    // More than half without a trace: the server forgot, not the user.
    let most = try await unwatchedAfterUpgrade(silent: 6)
    #expect(most.isEmpty)
    let all = try await unwatchedAfterUpgrade(silent: 10)
    #expect(all.isEmpty)
}

@Test func upgradeJudgesEachServerByItself() async throws {
    let files = Files()
    defer { files.remove() }
    var rows: [(media: String, completed: Bool)] = []
    var servers: [FakeServer] = []
    // Different shows, so that neither server says anything about the other's.
    for (id, tmdb) in [("srv", "1"), ("lost", "2")] {
        var server = FakeServer(id)
        server.shows = [show("show", server: id, title: id, ids: ["tmdb": tmdb])]
        var episodes: [MediaItem] = []
        for number in 1...3 {
            rows.append((try oldEpisode("e\(number)", show: "show", 1, number, title: id, server: id), true))
            let silent = id == "lost" || number == 1
            episodes.append(silent ? episode("e\(number)", server: id, of: "show", 1, number, title: id, user: UserState())
                                   : episode("e\(number)", server: id, of: "show", 1, number, title: id))
        }
        server.episodes = ["show": episodes]
        servers.append(server)
    }
    try writeVersionOne(files.history, rows)
    let store = WorkStore(fileURL: files.works)
    await HistoryUpgrade.run(clients: servers, history: ViewingHistory(fileURL: files.history), store: store, now: noon)
    let kept = WorkPlace(server: "srv", series: "show", season: 1), lost = WorkPlace(server: "lost", series: "show", season: 1)
    #expect((1...3).map { store.isWatched(at: kept, episode: $0) } == [false, true, true])
    #expect((1...3).map { store.isWatched(at: lost, episode: $0) } == [true, true, true])
}

/// Show "a" can be read at once, show "b" only the second time. Of each, the given number of finished episodes has a trace
/// of a play on the server, then come those without one. Returns the unwatched ones after both runs.
private func unwatchedAfterTwoLooks(a: (traced: Int, silent: Int), b: (traced: Int, silent: Int)) async throws -> [String] {
    let files = Files()
    defer { files.remove() }
    var rows: [(media: String, completed: Bool)] = [], library: [String: [MediaItem]] = [:]
    for (id, count) in [("a", a), ("b", b)] {
        for number in 1...(count.traced + count.silent) {
            rows.append((try oldEpisode("\(id)\(number)", show: id, 1, number, title: id), true))
            library[id, default: []].append(episode("\(id)\(number)", of: id, 1, number, title: id,
                                                    user: number <= count.traced ? UserState(playCount: 1) : UserState()))
        }
    }
    try writeVersionOne(files.history, rows)
    let history = ViewingHistory(fileURL: files.history)
    var server = FakeServer()
    server.shows = [show("a", title: "a", ids: ["tmdb": "1"]), show("b", title: "b", ids: ["tmdb": "2"])]
    server.episodes = ["a": library["a"] ?? []]
    let first = WorkStore(fileURL: files.works)
    await HistoryUpgrade.run(clients: [server], history: history, store: first, now: noon)
    // A trace needs no verdict. Without one nothing is said yet, and the row can still be found.
    let season = WorkPlace(server: "srv", series: "a", season: 1)
    let early = try records(files.history)
    for number in 1...(a.traced + a.silent) {
        #expect(first.isWatched(at: season, episode: number) == (number <= a.traced ? true : nil))
        #expect(early[number - 1].itemID == (number <= a.traced ? "a\(number)" : nil))
    }

    server.episodes = library
    let second = WorkStore(fileURL: files.works)
    await HistoryUpgrade.run(clients: [server], history: history, store: second, now: noon.addingTimeInterval(60))
    #expect(try records(files.history).allSatisfy { $0.itemID != nil })
    var unwatched: [String] = []
    for (id, count) in [("a", a), ("b", b)] {
        for number in 1...(count.traced + count.silent) {
            let watched = second.isWatched(at: WorkPlace(server: "srv", series: id, season: 1), episode: number)
            #expect(watched != nil)
            if watched == false { unwatched.append("\(id)\(number)") }
        }
    }
    return unwatched
}

@Test func upgradeJudgesAServerOnlyAfterACompleteLook() async throws {
    // One of two looks like a server that remembers. Most of the rest shows that it does not.
    let lost = try await unwatchedAfterTwoLooks(a: (traced: 1, silent: 1), b: (traced: 0, silent: 5))
    #expect(lost.isEmpty)
    // What the first look filled still counts: by themselves the rows left would look like a lost history.
    let kept = try await unwatchedAfterTwoLooks(a: (traced: 3, silent: 1), b: (traced: 1, silent: 2))
    #expect(kept == ["a4", "b2", "b3"])
    let late = try await unwatchedAfterTwoLooks(a: (traced: 0, silent: 2), b: (traced: 4, silent: 0))
    #expect(late == ["a1", "a2"])
}

@Test func upgradeRemembersWhetherAServerKeepsItsHistory() async throws {
    for keeps in [true, false] {
        let files = Files()
        defer { files.remove() }
        try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true),
                                            (try oldEpisode("e2", show: "show", 1, 2), true)])
        let history = ViewingHistory(fileURL: files.history)
        let state = keeps ? UserState(played: true, playCount: 1) : UserState()
        var server = FakeServer()
        server.shows = [show("show", ids: ["tmdb": "1"])]
        server.episodes = ["show": [episode("e1", of: "show", 1, 1, user: state), episode("e2", of: "show", 1, 2, user: state),
                                    episode("e3", of: "show", 1, 3, user: UserState())]]
        await HistoryUpgrade.run(clients: [server], history: history, store: WorkStore(fileURL: files.works), now: noon)

        // An earlier version was used again: one more row, too little to judge by itself.
        try addVersionOne(files.history, 2, try oldEpisode("e3", show: "show", 1, 3), completed: true, at: noon.addingTimeInterval(600))
        let store = WorkStore(fileURL: files.works)
        await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon.addingTimeInterval(3600))
        #expect(try records(files.history)[2].itemID == "e3")
        #expect(store.isWatched(at: WorkPlace(server: "srv", series: "show", season: 1), episode: 3) == !keeps)
    }
}

@Test func upgradeWaitsUntilWhatWasTakenBackIsSaved() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true),
                                        (try oldEpisode("e2", show: "show", 1, 2), true),
                                        (try oldEpisode("e3", show: "show", 1, 3), false)])
    let history = ViewingHistory(fileURL: files.history)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1, user: UserState()), episode("e2", of: "show", 1, 2),
                                episode("e3", of: "show", 1, 3)]]
    // The file opens, but takes no marks.
    let store = WorkStore(fileURL: files.works)
    try execute(files.works, "CREATE TRIGGER full BEFORE INSERT ON facts BEGIN SELECT RAISE(ABORT, 'disk full'); END")
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    #expect(try records(files.history).map(\.itemID) == [nil, nil, "e3"])

    // The app was quit before they could be saved.
    try execute(files.works, "DROP TRIGGER full")
    let next = WorkStore(fileURL: files.works)
    await HistoryUpgrade.run(clients: [server], history: history, store: next, now: noon.addingTimeInterval(60))
    #expect(try records(files.history).map(\.itemID) == ["e1", "e2", "e3"])
    let season = WorkPlace(server: "srv", series: "show", season: 1)
    #expect(next.isWatched(at: season, episode: 1) == false)
    #expect(next.isWatched(at: season, episode: 2) == true)
}

@Test func upgradeLooksAgainAfterAnEarlierVersionWasUsed() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("gone", show: "elsewhere", 1, 1), true)])
    let store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1)]]
    await HistoryUpgrade.run(clients: [server], history: ViewingHistory(fileURL: files.history), store: store, now: noon)
    let lists = server.lists.count

    // A file played since is no reason to list the library.
    let file = try json(["id": oldDigest("file", "/Movies/a.mkv"), "title": "a", "kind": "video", "genres": []])
    try addVersionOne(files.history, 1, file, completed: false, at: noon.addingTimeInterval(600))
    await HistoryUpgrade.run(clients: [server], history: ViewingHistory(fileURL: files.history), store: store,
                             now: noon.addingTimeInterval(3600))
    #expect(server.lists.count == lists)

    try addVersionOne(files.history, 2, try oldEpisode("e1", show: "show", 1, 1), completed: true, at: noon.addingTimeInterval(1200))
    await HistoryUpgrade.run(clients: [server], history: ViewingHistory(fileURL: files.history), store: store,
                             now: noon.addingTimeInterval(7200))
    #expect(try records(files.history).map(\.itemID) == [nil, nil, "e1"])
    #expect(store.isWatched(at: WorkPlace(server: "srv", series: "show", season: 1), episode: 1) == true)
    // Once is enough.
    let after = server.lists.count
    await HistoryUpgrade.run(clients: [server], history: ViewingHistory(fileURL: files.history), store: store,
                             now: noon.addingTimeInterval(10800))
    #expect(server.lists.count == after)
}

@Test func upgradeDoesNotJudgeOneEpisodeBeforeTheRestCouldBeRead() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("a1", show: "a", 1, 1), true),
                                        (try oldEpisode("b1", show: "b", 1, 1, title: "乙"), true),
                                        (try oldEpisode("b2", show: "b", 1, 2, title: "乙"), true)])
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("a", ids: ["tmdb": "1"]), show("b", title: "乙", ids: ["tmdb": "2"])]
    server.episodes = ["a": [episode("a1", of: "a", 1, 1, user: UserState())]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    let season = WorkPlace(server: "srv", series: "a", season: 1)
    #expect(store.isWatched(at: season, episode: 1) == nil)
    #expect(try records(files.history)[0].serverID == nil)

    server.episodes["b"] = [episode("b1", of: "b", 1, 1, title: "乙"), episode("b2", of: "b", 1, 2, title: "乙")]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon.addingTimeInterval(60))
    #expect(try records(files.history).map(\.itemID) == ["a1", "b1", "b2"])
    #expect(store.isWatched(at: season, episode: 1) == false)
}

@Test func upgradeTriesAgainWhatAServerCouldNotAnswer() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), false),
                                        (try oldEpisode("f1", show: "second", 1, 1), false)])
    let before = try snapshots(files.history)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var down = FakeServer("elsewhere")
    down.isDown = true
    var server = FakeServer()
    server.shows = [show("show", ids: [:]), show("second", ids: [:])]
    server.episodes = ["second": [episode("f1", of: "second", 1, 1)]]
    await HistoryUpgrade.run(clients: [down, server], history: history, store: store, now: noon)
    // The unread show stays as it was: its episode may well be there. The rest is filled.
    #expect(try snapshots(files.history)[0] == before[0])
    #expect(try records(files.history)[1].itemID == "f1")

    server.episodes["show"] = [episode("e1", of: "show", 1, 1)]
    await HistoryUpgrade.run(clients: [down, server], history: history, store: store, now: noon.addingTimeInterval(60))
    #expect(try records(files.history)[0].itemID == "e1")
}

@Test func upgradeFailingMidwayLeavesEveryRecordAsItWas() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true),
                                        (try oldEpisode("e2", show: "show", 1, 2), true)])
    // The first row can be rewritten, the second can't.
    try execute(files.history, """
        CREATE TRIGGER broken BEFORE UPDATE ON sessions WHEN old.session = '\(sessionID(1))'
        BEGIN SELECT RAISE(ABORT, 'disk trouble'); END
        """)
    let before = try snapshots(files.history)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1), episode("e2", of: "show", 1, 2)]]
    let user = server.account.userId
    let items = [episode("e1", of: "show", 1, 1), episode("e2", of: "show", 1, 2)].map { ViewingMedia.library($0, userID: user) }
    await #expect(throws: (any Error).self) {
        try await history.identify(items: Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) }), series: [:])
    }
    #expect(try snapshots(files.history) == before)

    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    #expect(try snapshots(files.history) == before)
    let summary = try await ViewingHistory(fileURL: files.history).summary(year: 2026)
    #expect(summary.total.wallSeconds == 120 && summary.completedCount == 2)

    // A failure is not taken for an answer: the next run fills them.
    try execute(files.history, "DROP TRIGGER broken")
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon.addingTimeInterval(60))
    #expect(try records(files.history).map(\.itemID) == ["e1", "e2"])
    #expect(try snapshots(files.backup) == before)
}

@Test func upgradeCancelledChangesNothing() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true)])
    let before = try snapshots(files.history)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: [:])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1)]]
    let clients = [server]
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        await HistoryUpgrade.run(clients: clients, history: history, store: store, now: noon)
    }
    await task.value
    #expect(try snapshots(files.history) == before)
    await HistoryUpgrade.run(clients: clients, history: history, store: store, now: noon)
    #expect(try records(files.history)[0].itemID == "e1")
}

@Test func upgradeWithoutTheWorksFileForgetsNothingTakenBack() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true),
                                        (try oldEpisode("e2", show: "show", 1, 2), true),
                                        (try oldEpisode("e3", show: "show", 1, 3), true),
                                        (try oldEpisode("e4", show: "show", 1, 4), false)])
    let damaged = Data(String(repeating: "not a database ", count: 500).utf8)
    try damaged.write(to: files.works)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1, user: UserState()), episode("e2", of: "show", 1, 2),
                                episode("e3", of: "show", 1, 3), episode("e4", of: "show", 1, 4)]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    let season = WorkPlace(server: "srv", series: "show", season: 1)
    #expect((1...3).map { store.isWatched(at: season, episode: $0) } == [false, true, true])
    // Nothing could be saved, so the finished rows wait together: alone, the first one would look like a lost history.
    #expect(try records(files.history).map(\.serverID) == [nil, nil, nil, "srv"])
    let summary = try await history.summary(year: 2026, works: store.index)
    #expect(summary.total.wallSeconds == 240 && summary.completedCount == 3)
    #expect(try Data(contentsOf: files.works) == damaged)

    try FileManager.default.removeItem(at: files.works)
    let working = WorkStore(fileURL: files.works)
    await HistoryUpgrade.run(clients: [server], history: history, store: working, now: noon.addingTimeInterval(60))
    #expect(try records(files.history).map(\.itemID) == ["e1", "e2", "e3", "e4"])
    #expect((1...3).map { working.isWatched(at: season, episode: $0) } == [false, true, true])
}

@Test func upgradeWithoutTheWorksFileStillFillsRecords() async throws {
    let files = Files()
    defer { files.remove() }
    try writeVersionOne(files.history, [(try oldEpisode("e1", show: "show", 1, 1), true)])
    let damaged = Data(String(repeating: "not a database ", count: 500).utf8)
    try damaged.write(to: files.works)
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    var server = FakeServer()
    server.shows = [show("show", ids: ["tmdb": "1"])]
    server.episodes = ["show": [episode("e1", of: "show", 1, 1)]]
    await HistoryUpgrade.run(clients: [server], history: history, store: store, now: noon)
    #expect(try records(files.history)[0].itemID == "e1")
    let summary = try await history.summary(year: 2026, works: store.index)
    #expect(summary.total.wallSeconds == 60 && summary.completedCount == 1)
    #expect(try Data(contentsOf: files.works) == damaged)
}

// MARK: Ids

@Test func historyIdsAreThoseOfEarlierVersions() throws {
    var item = episode("e1", of: "show", 1, 1)
    item.providerIds = ["Tmdb": "5", "Official Website": "https://example.invalid/e1"]
    let media = ViewingMedia.library(item, userID: "u")
    #expect(media.id == oldDigest("library", "srv", "u", "e1"))
    #expect(media.seriesID == oldDigest("library", "srv", "u", "show"))
    #expect(media.providerIDs == ["tmdb": "5"])

    let file = ViewingMedia.external(URL(fileURLWithPath: "/Movies/../Movies/片.mkv"))
    #expect(file.id == oldDigest("file", "/Movies/片.mkv") && file.title == "片" && file.kind == "video")
    let stream = ViewingMedia.external(try #require(URL(string: "https://host.invalid:8443/v/1.m3u8?token=secret")))
    #expect(stream.id == oldDigest("stream", "https", "host.invalid", "8443", "/v/1.m3u8") && stream.title == "网络视频")
    #expect(WorkQuery(file) == nil && WorkQuery(stream) == nil)
    for one in [media, file, stream] {
        let saved = String(decoding: try JSONEncoder().encode(one), as: UTF8.self)
        #expect(!saved.contains("secret") && !saved.contains("invalid") && !saved.contains("mkv"))
    }
}

// MARK: One work

@Test func oneShowOnTwoServersAndAfterARebuildCountsOnce() async throws {
    let files = Files()
    defer { files.remove() }
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    let ids = ["tmdb": "1"]
    let watched = [episode("a1", server: "a", of: "sa", 1, 1, ids: ids), episode("b1", server: "b", of: "sb", 1, 1, ids: ids),
                   episode("a3", server: "a", of: "sa", 1, 3, ids: ids),
                   episode("new2", server: "a", of: "rebuilt", 1, 2, ids: ids)]
    for (i, item) in watched.enumerated() {
        store.ensure(item)
        try await history.save(played(.library(item, userID: "u"), minute: i))
    }
    // Recorded before ids were kept, and gone from the library since.
    let old = ViewingMedia(id: "old", title: "旧标题", kind: "episode", seriesID: "old-show", seriesTitle: "旅", season: 1, episode: 4)
    try await history.save(played(old, minute: 9))

    let summary = try await history.summary(year: 2026, works: store.index)
    #expect(summary.byWorkID.count == 1)
    #expect(summary.byWorkID.first?.value.wallSeconds == 150)
    #expect(summary.bySeriesID.count == 4)
    let review = YearReview(year: 2026, summary: summary)
    #expect(review.works == 1 && review.seconds == 150)
    #expect(review.favorites.first?.episodes == 4)
    #expect(review.favorites.first?.title == "旅")
}

@Test func twoShowsOfOneTitleStayTwo() async throws {
    let files = Files()
    defer { files.remove() }
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    for (i, item) in [episode("x", of: "anime", 1, 1, title: "海贼王", ids: ["tmdb": "37854"]),
                      episode("y", of: "live", 1, 1, title: "海贼王", ids: ["tmdb": "111110"])].enumerated() {
        store.ensure(item)
        try await history.save(played(.library(item, userID: "u"), minute: i))
    }
    let two = YearReview(year: 2026, summary: try await history.summary(year: 2026, works: store.index))
    #expect(two.works == 2)
    // An old record could be either, so it joins neither.
    let old = ViewingMedia(id: "old", title: "旧标题", kind: "episode", seriesID: "old-show", seriesTitle: "海贼王", season: 1, episode: 1)
    try await history.save(played(old, minute: 9))
    let three = YearReview(year: 2026, summary: try await history.summary(year: 2026, works: store.index))
    #expect(three.works == 3)
}

@Test func anEpisodeNumberedTwoWaysCountsOnce() async throws {
    let files = Files()
    defer { files.remove() }
    let history = ViewingHistory(fileURL: files.history), store = WorkStore(fileURL: files.works)
    // One server follows TMDB, where the second season runs on as S1E29. The other one splits the seasons.
    let merged = WorkPlace(server: "a", series: "sa", season: 1), split = WorkPlace(server: "b", series: "sb", season: 2)
    #expect(store.link(merged, subject: 400602, origin: .saved, title: "葬送的芙莉莲"))
    #expect(store.link(merged, subject: 515759, origin: .saved, title: "葬送的芙莉莲 第二季", episodes: 29...38, offset: 28))
    #expect(store.link(split, subject: 515759, origin: .saved))
    let first = episode("a28", server: "a", of: "sa", 1, 28, title: "葬送的芙莉莲")
    let absolute = episode("a29", server: "a", of: "sa", 1, 29, title: "葬送的芙莉莲")
    let seasonal = episode("b1", server: "b", of: "sb", 2, 1, title: "葬送的芙莉莲")
    for (i, item) in [first, absolute, seasonal].enumerated() {
        store.ensure(item)
        try await history.save(played(.library(item, userID: "u"), minute: i))
    }
    let summary = try await history.summary(year: 2026, works: store.index)
    for item in [absolute, seasonal] {
        let match = try #require(summary.matches[ViewingMedia.library(item, userID: "u").id])
        #expect(match.subject == 515759 && match.episode == 1)
    }
    #expect(summary.byWorkID.count == 2)
    let second = try #require(YearReview(year: 2026, summary: summary).favorites.first)
    #expect(second.title == "葬送的芙莉莲 第二季" && second.seconds == 60 && second.episodes == 1)
}
