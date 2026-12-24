import Foundation

/// An episode or film was finished or marked in Aroha. The only thing that may lead to a write elsewhere.
public struct WatchChange: Sendable {
    public let items: [MediaItem]
    public let watched: Bool
    public let isManual: Bool
    public let date: Date
}

/// Works, their ids, what was watched and where to resume, in `works.sqlite`. Reads are in memory and never write.
/// When the file can't be opened it is left alone and the session goes on without it.
public final class WorkStore: @unchecked Sendable {
    public static let shared = WorkStore(fileURL: ArohaPaths.appSupport.appendingPathComponent("works.sqlite"),
                                         savedMap: ArohaPaths.appSupport.appendingPathComponent("bangumi_map.json"))

    private let writer = NSLock() // one change at a time; guards `database`
    private let database: SQLiteFile?
    private let lock = NSLock()   // guards everything below, never held during disk access
    private var state = WorkState()
    private var offlineData: (any WorkCrosswalk)?
    private var changeStreams: [UUID: AsyncStream<WatchChange>.Continuation] = [:]
    private var updateStreams: [UUID: AsyncStream<Void>.Continuation] = [:]

    /// `savedMap`: the links of earlier versions, "<server>/<series>#<season>" → subject. Only ever read.
    public init(fileURL: URL?, savedMap: URL? = nil) {
        var opened: SQLiteFile?
        if let fileURL {
            do {
                let file = try SQLiteFile(fileURL, version: 1, create: Self.createTables)
                state = try Self.load(file)
                opened = file
            } catch {
                Log.error("works", "works.sqlite can't be used, nothing will be saved this session: \(error)")
            }
        }
        database = opened
        guard let savedMap, let data = try? Data(contentsOf: savedMap),
              let map = try? JSONDecoder().decode([String: Int].self, from: data) else { return }
        change { draft in
            for (key, subject) in map.sorted(by: { $0.key < $1.key }) {
                guard let hash = key.lastIndex(of: "#"), let slash = key.firstIndex(of: "/"), slash < hash,
                      let season = Int(key[key.index(after: hash)...]) else { continue }
                draft.importSaved(WorkPlace(server: String(key[..<slash]), series: String(key[key.index(after: slash)..<hash]),
                                            season: season), subject: subject, at: Date())
            }
        }
    }

    // MARK: Reading

    private func read<T>(_ body: (inout WorkState) -> T) -> T { lock.withLock { body(&state) } }

    /// false: what was decided so far may not outlive this session.
    var isPersistent: Bool { writer.withLock { database != nil && unsaved.isEmpty } }

    public var index: WorkIndex { read { $0.index } }
    /// Grows whenever something may resolve differently.
    public var aliasRevision: Int { read { $0.revision } }
    public var crosswalk: (any WorkCrosswalk)? {
        get { lock.withLock { offlineData } }
        set { lock.withLock { offlineData = newValue } }
    }

    public func match(_ item: MediaItem) -> WorkMatch? {
        guard let query = WorkQuery(item) else { return nil }
        return read { $0.index.resolve(query) }
    }

    public func work(_ id: WorkID) -> Work? { read { $0.index.work(id) } }
    public func work(subject: Int) -> Work? {
        read { state in state.index.work(subject: subject).flatMap { state.index.work($0) } }
    }
    /// Everything ever attached, oldest first. `retired` tells what no longer counts.
    public func aliases(of id: WorkID) -> [WorkAlias] { read { $0.index.aliases(of: id) } }

    /// nil for specials: they belong to the show but have no chapter there.
    public func subject(at place: WorkPlace, episode: Int? = nil) -> Int? {
        let match = read { $0.index.resolve($0.index.query(place, episode: episode)) }
        return match.season == 0 ? nil : match.subject
    }

    public func places(subject: Int) -> [WorkPlace] { read { $0.index.places(subject: subject) } }
    /// Seasons on media servers that may be a subject of this title, but aren't linked to any.
    public func unlinked(title: String, season: Int) -> [WorkPlace] { read { $0.index.unlinked(title: title, season: season) } }

    /// Names to store a setting of this show under: write the first, read them in order, a reset removes all of them.
    /// `legacy`: the name earlier versions used. It comes last, or not at all where other seasons still depend on it.
    public func settingKeys(for item: MediaItem, perSeason: Bool, legacy: String? = nil) -> [String] {
        guard let query = WorkQuery(item) else { return legacy.map { [$0] } ?? [] }
        return read { $0.index.settingKeys(query, perSeason: perSeason, legacy: legacy) }
    }

    // MARK: Links

    @discardableResult
    public func ensure(_ item: MediaItem) -> WorkMatch? {
        guard let query = WorkQuery(item) else { return nil }
        change { $0.ensure(query, at: Date()) }
        return match(item)
    }

    func ensure(_ items: [MediaItem]) {
        change { draft in
            for query in items.compactMap({ WorkQuery($0) }) { draft.ensure(query, at: Date()) }
        }
    }

    /// Links a season (or film) to a subject. With `episodes` only that part of it, as a detail of the season's link:
    /// `origin` then counts only when the season has none. false: refused, another link stands.
    @discardableResult
    public func link(_ place: WorkPlace, subject: Int, origin: LinkOrigin, title: String? = nil, seriesTitle: String? = nil,
                     seriesIDs: [String: String] = [:], episodes: ClosedRange<Int>? = nil, offset: Int = 0) -> Bool {
        change {
            $0.link(place, subject: subject, origin: origin, title: title, seriesTitle: seriesTitle, seriesIDs: seriesIDs,
                    episodes: episodes, offset: offset, at: Date())
        }
    }

    public func rename(subject: Int, title: String, year: Int?) {
        change { $0.rename(subject: subject, title: title, year: year) }
    }

    public func hasCorrection(_ place: WorkPlace) -> Bool { read { $0.index.correction(place) != nil } }

    /// Takes back the latest correction or split. What stood before it counts again.
    @discardableResult
    public func undoCorrection(_ place: WorkPlace) -> Bool {
        change { draft in
            guard let last = draft.state.index.correction(place) else { return false }
            draft.retire(batch: last.batch, at: Date())
            draft.keepChoice(place, at: Date())
            return true
        }
    }

    /// The season becomes a work of its own without a subject, whatever its ids say.
    @discardableResult
    public func split(_ place: WorkPlace) -> WorkID? { change { $0.split(place, at: Date()) } }

    // MARK: Watched and resume

    /// Whole series and seasons, music and the like come back unchanged.
    public func state(of item: MediaItem, server: UserState) -> UserState {
        read { state in
            state.refreshUnits()
            return state.merged(item, server)
        }
    }

    /// `isFresh` false: a copy kept from earlier, like a finished download. Its ids and state may be out of date.
    public func recordStarted(_ item: MediaItem, isFresh: Bool = true, at date: Date = Date()) {
        guard let query = watchable(item) else { return }
        change { draft in
            draft.ensure(isFresh ? query : draft.state.index.settled(query), at: date)
            draft.observe(item, isFresh: isFresh, at: date)
        }
    }

    public func recordProgress(_ item: MediaItem, position: Double, duration: Double, at date: Date = Date()) {
        guard let query = watchable(item), position.isFinite, position >= 0 else { return }
        change { draft in
            draft.learn(draft.state.index.settled(query), at: date)
            draft.progress(item, WatchProgress(position: position, duration: duration.isFinite ? max(0, duration) : 0, date: date))
        }
    }

    public func recordFinished(_ item: MediaItem, at date: Date = Date()) {
        record([item], container: nil, true, .played, at: date)
    }

    /// `container`: the season or series the user marked; the server is then told once, for all of it.
    public func setWatched(_ items: [MediaItem], container: MediaItem? = nil, _ watched: Bool, at date: Date = Date()) {
        record(items, container: container, watched, .manual, at: date)
    }

    private func record(_ items: [MediaItem], container: MediaItem?, _ watched: Bool, _ kind: WatchMark.Kind, at date: Date) {
        let done = change { draft in
            let items = items.filter { watchable($0) != nil }
            // Names first: each new one may change which episode everything else is.
            for query in items.compactMap(watchable) { draft.learn(draft.state.index.settled(query), at: date) }
            var done: [MediaItem] = []
            for item in items {
                guard let (spot, unit) = draft.state.unit(item), draft.mark(spot, unit, watched, kind, at: date) else { continue }
                done.append(item)
                // One write for the whole container also replaces what still waits for its episodes.
                if container == nil { draft.enqueue(item.ref, watched, at: date) } else { draft.dequeue(item.ref) }
            }
            if let container { draft.enqueue(container.ref, watched, isContainer: true, at: date) }
            return done
        }
        guard !done.isEmpty else { return }
        let change = WatchChange(items: done, watched: watched, isManual: kind == .manual, date: date)
        for stream in lock.withLock({ Array(changeStreams.values) }) { stream.yield(change) }
    }

    /// A chapter marked on Bangumi from inside Aroha.
    public func setWatched(subject: Int, episode: Int, _ watched: Bool, at date: Date = Date()) {
        change { draft in
            let spot = WatchSpot(subject: subject, episode: episode)
            _ = draft.mark(spot, draft.state.unit(spot), watched, .manual, at: date)
        }
    }

    /// Items just read from a server, as it sent them: not from a cache, not merged.
    public func noteServerState(_ items: [MediaItem]) { noteServerState(items, at: Date()) }

    func noteServerState(_ items: [MediaItem], at date: Date) {
        change { draft in
            for query in items.compactMap({ $0.kind == .season ? WorkQuery($0) : nil }) where query.seasonSubject != nil {
                draft.ensure(query, at: date)
            }
            draft.state.refreshUnits()
            let news = items.filter { item in draft.state.unit(item).map { draft.isNews($0, watched: item.user.played) } ?? false }
            for query in news.compactMap(watchable) { draft.learn(query, at: date) }
            for item in news {
                guard let (spot, unit) = draft.state.unit(item) else { continue }
                draft.see(spot, unit, watched: item.user.played, lastPlayed: item.user.lastPlayed, at: date)
            }
        }
    }

    /// The account's chapters of a subject, by `ep`.
    public func noteBangumi(subject: Int, watched: Set<Int>, known: Set<Int>) {
        noteBangumi(subject: subject, watched: watched, known: known, at: Date())
    }

    func noteBangumi(subject: Int, watched: Set<Int>, known: Set<Int>, at date: Date) {
        change { draft in
            draft.state.refreshUnits()
            for episode in known.union(watched).sorted() where episode > 0 {
                let spot = WatchSpot(subject: subject, episode: episode), unit = draft.state.unit(spot)
                guard draft.isNews((spot, unit), watched: watched.contains(episode)) else { continue }
                draft.see(spot, unit, watched: watched.contains(episode), lastPlayed: nil, at: date)
            }
        }
    }

    /// Another account, or none: what Bangumi reported no longer applies. The user's own marks stay.
    public func forgetBangumi() { change { $0.forgetBangumi() } }

    /// The latest decision made in Aroha about an episode, nil when there is none.
    public func isWatched(at place: WorkPlace, episode: Int) -> Bool? {
        read { state in
            state.refreshUnits()
            let unit = state.unit(state.index.query(place, episode: episode))
            return WorkState.decision(state.facts(unit))?.watched
        }
    }

    /// The main episodes of these subjects that were watched, by `ep`, wherever that was.
    public func watchedEpisodes(subjects: Set<Int>) -> [Int: Set<Int>] { read { $0.watchedEpisodes(subjects) } }
    public func watchedEpisodes(subject: Int) -> Set<Int> { watchedEpisodes(subjects: [subject])[subject] ?? [] }

    /// How long an episode is, from the last time any copy of it was played.
    func duration(of item: MediaItem) -> Double? {
        read { state in
            state.refreshUnits()
            guard let unit = state.unit(item)?.unit else { return nil }
            return state.facts(unit).compactMap(\.fact.progress).filter { $0.duration > 0 }.max { $0.date < $1.date }?.duration
        }
    }

    /// Finished sessions of the viewing history, with their own dates, so anything decided at that time or later stands.
    /// `watched` false: the server shows that the user took it back.
    func importFinished(_ sessions: [(media: ViewingMedia, date: Date, watched: Bool)]) {
        change { draft in
            var known: [(spot: WatchSpot, date: Date, watched: Bool)] = []
            for (media, date, watched) in sessions {
                guard let record = WorkQuery(media) else { continue }
                // An old record must not bring back ids the server has corrected.
                let query = draft.state.index.settled(record), spot = WatchSpot(query, item: media.itemID)
                guard query.isFilm || spot.episode != nil || media.itemID != nil else { continue }
                draft.learn(query, at: date)
                known.append((spot, date, watched))
            }
            for (spot, date, watched) in known { _ = draft.mark(spot, draft.state.unit(spot), watched, .history, at: date) }
        }
    }

    private func watchable(_ item: MediaItem) -> WorkQuery? {
        item.kind == .series || item.kind == .season ? nil : WorkQuery(item)
    }

    // MARK: Observing

    /// What was finished or marked in Aroha, with its library items. For modules that sync it elsewhere.
    public func watchChanges() -> AsyncStream<WatchChange> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: WatchChange.self)
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { self?.changeStreams[id] = nil } }
        lock.withLock { changeStreams[id] = continuation }
        return stream
    }

    /// Fires after any change; several quick ones may arrive as one.
    public func updates() -> AsyncStream<Void> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in self?.lock.withLock { self?.updateStreams[id] = nil } }
        lock.withLock { updateStreams[id] = continuation }
        return stream
    }

    // MARK: Server writes (WatchSync)

    func pending(server: String? = nil) -> [PendingWatch] {
        read { $0.outbox.values.filter { server == nil || $0.ref.serverId == server } }.sorted { $0.revision < $1.revision }
    }

    func isCurrent(_ row: PendingWatch) -> Bool { read { $0.outbox[row.ref]?.revision == row.revision } }

    /// Removes the row unless a newer action has taken its place.
    func complete(_ row: PendingWatch) {
        change { draft in
            if draft.state.outbox[row.ref]?.revision == row.revision { draft.dequeue(row.ref) }
        }
    }

    func postpone(_ row: PendingWatch) {
        change { draft in
            guard var current = draft.state.outbox[row.ref], current.revision == row.revision else { return }
            current.attempts += 1
            draft.set(current)
        }
    }

    /// A mark on this item, or on this whole season or series, has not reached its server yet.
    public func isWaiting(_ ref: ItemRef) -> Bool { read { $0.outbox[ref] != nil } }

    /// What still waits for this user of the server, oldest first. Rows without a user become theirs. A server can fail
    /// to say who signed in; `user` is empty then, and only rows without one are sent.
    func claim(server: String, user: String) -> [PendingWatch] {
        change { draft in
            for var row in draft.state.outbox.values where row.ref.serverId == server && row.user == nil && !user.isEmpty {
                row.user = user
                draft.set(row)
            }
            return draft.state.outbox.values.filter { $0.ref.serverId == server && $0.user == (user.isEmpty ? nil : user) }
                .sorted { $0.revision < $1.revision }
        }
    }

    /// A later decision about the same episode, made on another server's copy or on Bangumi, says the opposite.
    func isOutdated(_ row: PendingWatch, _ item: MediaItem) -> Bool {
        guard !row.isContainer else { return false }
        return read { state in
            state.refreshUnits()
            guard let unit = state.unit(item)?.unit, let last = WorkState.decision(state.facts(unit)) else { return false }
            return last.watched != row.watched && last.date > row.date
        }
    }

    /// When Aroha itself last played it, for a season or series any episode of it on that server.
    func lastPlay(_ item: MediaItem) -> Date? {
        read { state in
            let facts: [WatchFact]
            if item.kind == .series || item.kind == .season {
                guard let place = WorkQuery(item)?.place else { return nil }
                facts = state.facts.filter { spot, _ in
                    spot.server == place.server && spot.series == place.series && (place.season == nil || spot.season == place.season)
                }.map(\.value)
            } else {
                state.refreshUnits()
                facts = state.unit(item).map { state.facts($0.unit).map(\.fact) } ?? []
            }
            return facts.flatMap { [$0.progress?.date, $0.mark?.kind == .played ? $0.mark?.date : nil] }.compactMap { $0 }.max()
        }
    }

    // MARK: Notes and old links (HistoryUpgrade)

    func note(_ key: String) -> String? { read { $0.meta[key] } }
    func setNote(_ key: String, _ value: String) { change { $0.setMeta(key, value) } }

    /// "<series>#<season>" or "<series>" (season 1) of the oldest versions, which knew one server only.
    func importLegacy(_ map: [String: Int], server: String) {
        var links: [WorkPlace: Int] = [:]
        // Both forms of one season can be there. The one that names it wins, as it did when they were read.
        for isNamed in [false, true] {
            for (key, subject) in map where !key.contains("/") && key.contains("#") == isNamed {
                let parts = key.split(separator: "#")
                guard let series = parts.first, let season = parts.count > 1 ? Int(parts[1]) : 1,
                      map["\(server)/\(series)#\(season)"] == nil else { continue }
                links[WorkPlace(server: server, series: String(series), season: season)] = subject
            }
        }
        change { draft in
            for (place, subject) in links.sorted(by: { ($0.key.series, $0.key.season ?? 0) < ($1.key.series, $1.key.season ?? 0) }) {
                draft.importSaved(place, subject: subject, at: Date())
            }
        }
    }

    // MARK: Changing

    /// What a locked or full disk refused, to be written with the next change. Guarded by `writer`.
    private var unsaved: [(sql: String, values: [SQLiteFile.Value])] = []

    @discardableResult
    private func change<T>(_ body: (inout WorkDraft) -> T) -> T {
        writer.lock()
        defer { writer.unlock() }
        var draft = WorkDraft(lock.withLock { state })
        let result = body(&draft)
        guard !draft.statements.isEmpty else { return result }
        if let database {
            unsaved += draft.statements
            do {
                try database.transaction {
                    for (sql, values) in unsaved { try database.run(sql, values) }
                }
                unsaved = []
            } catch {
                Log.error("works", "a change could not be saved yet: \(error)")
            }
        }
        let next = draft.state
        let streams = lock.withLock {
            state = next
            return Array(updateStreams.values)
        }
        for stream in streams { stream.yield() }
        return result
    }

    private static func createTables(_ file: SQLiteFile) throws {
        for sql in ["""
            CREATE TABLE works (id TEXT PRIMARY KEY, kind TEXT NOT NULL, title TEXT NOT NULL, year INTEGER,
                created REAL NOT NULL, merged TEXT) WITHOUT ROWID
            """, """
            CREATE TABLE aliases (row INTEGER PRIMARY KEY, namespace TEXT NOT NULL, value TEXT NOT NULL, season INTEGER,
                first INTEGER, last INTEGER, shift INTEGER NOT NULL, work TEXT NOT NULL, origin INTEGER NOT NULL,
                created REAL NOT NULL, retired REAL, label TEXT, batch INTEGER NOT NULL, identity INTEGER NOT NULL)
            """, """
            CREATE TABLE places (server TEXT NOT NULL, series TEXT NOT NULL, film INTEGER NOT NULL, title TEXT NOT NULL,
                year INTEGER, ids TEXT NOT NULL, PRIMARY KEY(server, series)) WITHOUT ROWID
            """, """
            CREATE TABLE facts (server TEXT NOT NULL, series TEXT NOT NULL, season INTEGER NOT NULL, episode INTEGER NOT NULL,
                watched INTEGER, kind TEXT, marked REAL, seen INTEGER, played REAL, cleared REAL,
                position REAL, duration REAL, moved REAL, PRIMARY KEY(server, series, season, episode)) WITHOUT ROWID
            """, """
            CREATE TABLE outbox (server TEXT NOT NULL, item TEXT NOT NULL, watched INTEGER NOT NULL, whole INTEGER NOT NULL,
                date REAL NOT NULL, attempts INTEGER NOT NULL, revision INTEGER NOT NULL, user TEXT,
                PRIMARY KEY(server, item)) WITHOUT ROWID
            """,
            "CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL) WITHOUT ROWID"] {
            try file.run(sql)
        }
    }

    private static func load(_ file: SQLiteFile) throws -> WorkState {
        var state = WorkState()
        var merged: [(WorkID, WorkID)] = []
        try file.run("SELECT id, kind, title, year, created, merged FROM works") { row in
            let id = WorkID(rawValue: row.text(0) ?? "")
            state.index.put(Work(id: id, kind: Work.Kind(rawValue: row.text(1) ?? "") ?? .other, title: row.text(2) ?? "",
                                 year: row.int(3), created: row.date(4) ?? .distantPast))
            if let target = row.text(5) { merged.append((id, WorkID(rawValue: target))) }
        }
        for (id, target) in merged { state.index.merge(id, into: target) }
        try file.run("""
            SELECT row, namespace, value, season, first, last, shift, work, origin, created, retired, label, batch, identity
            FROM aliases ORDER BY row
            """) { row in
            guard let number = row.int(0), let space = row.text(1).flatMap(WorkAlias.Namespace.init(rawValue:)),
                  let origin = row.int(8).flatMap(LinkOrigin.init(rawValue:)) else { return }
            let range = row.int(4).flatMap { first in row.int(5).flatMap { first <= $0 ? first...$0 : nil } }
            state.index.put(WorkAlias(namespace: space, value: row.text(2) ?? "", season: row.int(3), episodes: range,
                                      offset: row.int(6) ?? 0, work: WorkID(rawValue: row.text(7) ?? ""), origin: origin,
                                      created: row.date(9) ?? .distantPast, retired: row.date(10), label: row.text(11),
                                      row: number, batch: row.int(12) ?? number, isIdentity: row.int(13) == 1))
            state.lastRow = number
        }
        try file.run("SELECT server, series, film, title, year, ids FROM places") { row in
            let ids = try? JSONDecoder().decode([String: String].self, from: Data((row.text(5) ?? "").utf8))
            state.index.put(WorkIndex.Place(isFilm: row.int(2) == 1, title: row.text(3) ?? "", year: row.int(4), ids: ids ?? [:]),
                            at: WorkPlace(server: row.text(0) ?? "", series: row.text(1) ?? "", season: nil))
        }
        state.revision = 1
        try file.run("""
            SELECT server, series, season, episode, watched, kind, marked, seen, played, cleared, position, duration, moved
            FROM facts
            """) { row in
            var fact = WatchFact()
            if let watched = row.int(4), let kind = row.text(5).flatMap(WatchMark.Kind.init(rawValue:)), let date = row.date(6) {
                fact.mark = WatchMark(watched: watched == 1, kind: kind, date: date)
            }
            if let seen = row.int(7) { fact.seen = WatchSeen(watched: seen == 1, lastPlayed: row.date(8), cleared: row.date(9)) }
            if let date = row.date(12) { fact.progress = WatchProgress(position: row.number(10), duration: row.number(11), date: date) }
            func number(_ column: Int32) -> Int? { row.int(column).flatMap { $0 < 0 ? nil : $0 } }
            state.set(fact, at: WatchSpot(server: row.text(0) ?? "", series: row.text(1) ?? "", season: number(2), episode: number(3)))
        }
        try file.run("SELECT server, item, watched, whole, date, attempts, revision, user FROM outbox") { row in
            let ref = ItemRef(serverId: row.text(0) ?? "", itemId: row.text(1) ?? "")
            let revision = row.int(6) ?? 0
            state.outbox[ref] = PendingWatch(ref: ref, watched: row.int(2) == 1, isContainer: row.int(3) == 1,
                                             date: row.date(4) ?? .distantPast, attempts: row.int(5) ?? 0, revision: revision,
                                             user: row.text(7))
            state.lastPending = max(state.lastPending, revision)
        }
        try file.run("SELECT key, value FROM meta") { row in
            if let key = row.text(0) { state.meta[key] = row.text(1) }
        }
        return state
    }
}
