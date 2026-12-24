import Foundation

/// Where something was seen, in the source's own numbering. Which work that is gets decided when reading, so a
/// correction, an undo or a split never rewrites what happened. Bangumi's own chapters have an empty server.
struct WatchSpot: Hashable, Sendable {
    var server: String
    var series: String
    var season: Int?
    var episode: Int?

    /// An episode without a number stands for itself.
    init(_ query: WorkQuery, item: String?) {
        if !query.isFilm, query.episode == nil, let item {
            (server, series, season, episode) = (query.place.server, item, nil, nil)
        } else {
            (server, series, season, episode) = (query.place.server, query.place.series, query.place.season, query.episode)
        }
    }

    init(subject: Int, episode: Int) {
        (server, series, season, self.episode) = ("", String(subject), nil, episode)
    }

    init(server: String, series: String, season: Int?, episode: Int?) {
        (self.server, self.series, self.season, self.episode) = (server, series, season, episode)
    }

    var place: WorkPlace { WorkPlace(server: server, series: series, season: season) }
}

/// One episode or film, whichever sources know it.
struct WatchUnit: Hashable, Sendable { let work: WorkID; let season: Int?; let episode: Int? }

struct WatchMark: Hashable, Sendable {
    enum Kind: String, Sendable { case played, manual, history, observed }
    var watched: Bool
    var kind: Kind
    var date: Date
}

/// What a server or Bangumi last reported. `cleared`: when it was last seen as not watched.
struct WatchSeen: Hashable, Sendable { var watched: Bool; var lastPlayed: Date?; var cleared: Date? }

struct WatchProgress: Hashable, Sendable { var position: Double; var duration: Double; var date: Date }

struct WatchFact: Hashable, Sendable { var mark: WatchMark?; var seen: WatchSeen?; var progress: WatchProgress? }

/// A server write that has not been confirmed.
struct PendingWatch: Hashable, Sendable {
    let ref: ItemRef
    let watched: Bool
    /// A whole season or series.
    let isContainer: Bool
    let date: Date
    var attempts: Int
    /// Differs once a newer action takes this one's place.
    let revision: Int
    /// Whose mark it is on that server. nil until the first attempt to send it.
    var user: String?
}

struct WorkState: Sendable {
    var index = WorkIndex()
    private(set) var facts: [WatchSpot: WatchFact] = [:]
    var outbox: [ItemRef: PendingWatch] = [:]
    var meta: [String: String] = [:]
    var revision = 0
    var lastRow = 0
    var lastPending = 0
    private var units: [WatchUnit: Set<WatchSpot>] = [:]
    private var unitsRevision = 0

    // MARK: Episodes

    func unit(_ spot: WatchSpot) -> WatchUnit {
        if spot.server.isEmpty {
            let id = Int(spot.series).flatMap(index.work(subject:)) ?? WorkID(rawValue: "bangumi:\(spot.series)")
            return WatchUnit(work: id, season: nil, episode: spot.episode)
        }
        return unit(index.query(spot.place, episode: spot.episode))
    }

    func unit(_ query: WorkQuery) -> WatchUnit {
        let match = index.resolve(query)
        return WatchUnit(work: match.work, season: match.season, episode: match.episode)
    }

    /// The caller's own ids count, also when nothing was saved for that show yet.
    func unit(_ item: MediaItem) -> (spot: WatchSpot, unit: WatchUnit)? {
        guard item.kind != .series, item.kind != .season, let query = WorkQuery(item) else { return nil }
        let spot = WatchSpot(query, item: item.ref.itemId)
        return (spot, spot.series == query.place.series ? unit(query) : unit(spot))
    }

    mutating func refreshUnits() {
        guard unitsRevision != revision else { return }
        units = [:]
        for (place, spots) in Dictionary(grouping: facts.keys, by: \.place) {
            // One answer fits a whole season, unless a part of it goes elsewhere.
            guard spots.count > 1, !place.server.isEmpty, place.season != nil, let first = spots.compactMap(\.episode).first,
                  !index.hasParts(index.query(place, episode: nil)),
                  case let known = unit(index.query(place, episode: first)), let number = known.episode else {
                for spot in spots { units[unit(spot), default: []].insert(spot) }
                continue
            }
            for spot in spots {
                let unit = WatchUnit(work: known.work, season: known.season, episode: spot.episode.map { $0 - first + number })
                units[unit, default: []].insert(spot)
            }
        }
        unitsRevision = revision
    }

    mutating func set(_ fact: WatchFact?, at spot: WatchSpot) {
        if facts[spot] == nil, fact != nil, unitsRevision == revision { units[unit(spot), default: []].insert(spot) }
        facts[spot] = fact
    }

    /// Needs `refreshUnits` since the last link change.
    func facts(_ unit: WatchUnit) -> [(spot: WatchSpot, fact: WatchFact)] {
        (units[unit] ?? []).compactMap { spot in facts[spot].map { (spot, $0) } }
    }

    static func decision(_ facts: [(spot: WatchSpot, fact: WatchFact)]) -> WatchMark? {
        facts.compactMap(\.fact.mark).max { ($0.date, $0.kind == .manual ? 1 : 0) < ($1.date, $1.kind == .manual ? 1 : 0) }
    }

    /// The server's state of an item with everything known elsewhere. Feeding the result back in changes nothing.
    func merged(_ item: MediaItem, _ server: UserState) -> UserState {
        guard !facts.isEmpty, let (own, unit) = self.unit(item) else { return server }
        let known = facts(unit)
        guard !known.isEmpty else { return server }
        var state = server
        let decision = Self.decision(known)
        let progress = known.compactMap(\.fact.progress).max { $0.date < $1.date }

        // Resume: the latest playback, wherever it was.
        var time = server.lastPlayed ?? .distantPast
        var length = item.runtime ?? 0
        if let progress {
            let reported = WatchGate.reportable(progress.position, duration: progress.duration, passed: false)
            let isEcho = server.position > 0
                && (abs(server.position - reported) <= 2 || abs(server.position - progress.position) <= 2)
            if isEcho || progress.date >= time {
                state.position = progress.position
                state.lastPlayed = progress.date
                time = progress.date
                if progress.duration > 0 { length = progress.duration }
            }
        }
        if let manual = known.compactMap(\.fact.mark).filter({ $0.kind == .manual }).map(\.date).max(), time < manual {
            state.position = 0
        }

        // Watched: the latest decision made here, else any source that says so.
        if let decision, decision.watched {
            state.played = true
        } else if let decision {
            // Taken back by hand. Only something that happened after that may set it again.
            let since = Self.reopens(decision, progress?.date)
            func counts(_ seen: WatchSeen) -> Bool { Self.outlives(seen, decision, since: since) }
            let noted = known.first { $0.spot == own }?.fact.seen
            // A page can still hold a copy from before. Its old date gives it away; what was noted since decides then.
            let now = WatchSeen(watched: server.played, lastPlayed: server.lastPlayed,
                                cleared: server.lastPlayed == nil ? noted?.cleared : nil)
            state.played = counts(now) || (server.played && noted.map(counts) == true)
                || known.contains { $0.spot != own && $0.fact.seen.map(counts) == true }
            if counts(now) { state.lastPlayed = server.lastPlayed }
        } else {
            state.played = server.played || known.contains { $0.spot != own && $0.fact.seen?.watched == true }
        }
        if state.played, length > 0, state.position >= length * WatchGate.fraction { state.position = 0 }
        return state
    }

    /// When a play has to be later than, to count after a mark was taken back.
    private static func reopens(_ decision: WatchMark, _ progress: Date?) -> Date {
        max(decision.date, progress ?? .distantPast).addingTimeInterval(120)
    }

    /// A source says watched, and not just because it hasn't heard that the mark was taken back.
    private static func outlives(_ seen: WatchSeen, _ decision: WatchMark, since: Date) -> Bool {
        seen.watched && (seen.cleared.map { $0 > decision.date } == true || seen.lastPlayed.map { $0 > since } == true)
    }

    /// The same rule as in `merged`, without an item of a server at hand.
    static func isWatched(_ known: [(spot: WatchSpot, fact: WatchFact)]) -> Bool {
        guard let decision = decision(known) else { return known.contains { $0.fact.seen?.watched == true } }
        if decision.watched { return true }
        let since = reopens(decision, known.compactMap(\.fact.progress?.date).max())
        return known.contains { $0.fact.seen.map { outlives($0, decision, since: since) } == true }
    }

    /// Main episodes that count as watched, by `ep`, for each of the subjects.
    mutating func watchedEpisodes(_ subjects: Set<Int>) -> [Int: Set<Int>] {
        refreshUnits()
        let wanted = Dictionary(subjects.map { (unit(WatchSpot(subject: $0, episode: 1)).work, $0) }) { first, _ in first }
        var found: [Int: Set<Int>] = [:]
        for unit in units.keys where unit.season == nil {
            guard let subject = wanted[unit.work], let episode = unit.episode, episode > 0, Self.isWatched(facts(unit)) else { continue }
            found[subject, default: []].insert(episode)
        }
        return found
    }
}

/// One change: the new state and the rows that make it last. Nothing is visible until both are done.
struct WorkDraft {
    var state: WorkState
    private(set) var statements: [(sql: String, values: [SQLiteFile.Value])] = []

    init(_ state: WorkState) { self.state = state }

    private mutating func write(_ sql: String, _ values: [SQLiteFile.Value]) { statements.append((sql, values)) }

    // MARK: Works and links

    private mutating func save(_ work: Work) {
        state.index.put(work)
        write("INSERT OR REPLACE INTO works(id, kind, title, year, created) VALUES (?,?,?,?,?)",
              [.text(work.id.rawValue), .text(work.kind.rawValue), .text(work.title), .int(work.year), .date(work.created)])
    }

    private mutating func newWork(_ kind: Work.Kind, title: String, year: Int?, at date: Date) -> WorkID {
        let id = WorkID(rawValue: UUID().uuidString.lowercased())
        save(Work(id: id, kind: kind, title: title, year: year, created: date))
        return id
    }

    @discardableResult
    private mutating func add(_ key: WorkIndex.Key, season: Int? = nil, episodes: ClosedRange<Int>? = nil, offset: Int = 0,
                              to work: WorkID, origin: LinkOrigin, label: String?, batch: Int? = nil,
                              isIdentity: Bool = false, at date: Date) -> Int {
        // By time, so that two copies of the app writing to one file never use the same number.
        state.lastRow = max(state.lastRow + 1, Int(Date().timeIntervalSince1970 * 1_000_000))
        state.revision += 1
        let row = state.lastRow
        let alias = WorkAlias(namespace: key.namespace, value: key.value, season: season, episodes: episodes, offset: offset,
                              work: work, origin: origin, created: date, retired: nil, label: label, row: row,
                              batch: batch ?? row, isIdentity: isIdentity)
        state.index.put(alias)
        write("""
            INSERT INTO aliases(row, namespace, value, season, first, last, shift, work, origin, created, label, batch, identity)
            VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.int(row), .text(key.namespace.rawValue), .text(key.value), .int(season), .int(episodes?.lowerBound),
                  .int(episodes?.upperBound), .int(offset), .text(work.rawValue), .int(origin.rawValue), .date(date),
                  label.map { .text($0) } ?? .null, .int(alias.batch), .int(isIdentity ? 1 : 0)])
        return alias.batch
    }

    private mutating func retire(_ alias: WorkAlias, at date: Date) {
        state.revision += 1
        state.index.retire(alias, at: date)
        write("UPDATE aliases SET retired = ? WHERE row = ?", [.date(date), .int(alias.row)])
    }

    mutating func retire(batch: Int, at date: Date) {
        for alias in state.index.rows(batch: batch) { retire(alias, at: date) }
    }

    private mutating func work(subject: Int, title: String, year: Int?, origin: LinkOrigin, at date: Date) -> WorkID {
        if let id = state.index.work(subject: subject) { return id }
        let id = newWork(.anime, title: title, year: year, at: date)
        add(.init(namespace: .bangumi, value: String(subject)), to: id, origin: origin, label: nil, isIdentity: true, at: date)
        return id
    }

    mutating func rename(subject: Int, title: String, year: Int?) {
        guard !title.isEmpty, let id = state.index.work(subject: subject), var work = state.index.work(id) else { return }
        let before = work
        work.title = title
        work.year = year ?? work.year
        if work != before { save(work) }
    }

    private func title(_ name: String, season: Int?) -> String {
        guard !name.isEmpty, let season, season > 1 else { return name }
        return "\(name) 第 \(season) 季"
    }

    /// Remembers what a server says about a series or film, and repeats its season links for the ids it has.
    mutating func learn(_ query: WorkQuery, at date: Date) {
        let place = query.place.whole, old = state.index.places[place]
        let info = WorkIndex.Place(isFilm: query.isFilm, title: query.title.isEmpty ? old?.title ?? "" : query.title,
                                   year: query.year ?? old?.year, ids: query.ids.isEmpty ? old?.ids ?? [:] : query.ids)
        if info != old {
            state.index.put(info, at: place)
            if info.ids != old?.ids || info.isFilm != old?.isFilm { state.revision += 1 }
            let ids = (try? JSONEncoder().encode(info.ids)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
            write("INSERT OR REPLACE INTO places(server, series, film, title, year, ids) VALUES (?,?,?,?,?,?)",
                  [.text(place.server), .text(place.series), .int(info.isFilm ? 1 : 0), .text(info.title), .int(info.year),
                   .text(ids)])
        }
        let keys = info.query.linkKeys, dropped = Set(old?.query.linkKeys ?? []).subtracting(keys)
        for link in state.index.active(place.key) {
            // Links of earlier versions carry no title.
            if !info.title.isEmpty, link.episodes == nil, var work = state.index.work(link.work), work.title.isEmpty {
                work.title = title(info.title, season: link.season)
                save(work)
            }
            guard !link.isIdentity, info.isFilm || link.season != nil, state.index.subject(of: link.work) != nil else { continue }
            // Repeats made under an id the server has since corrected would mislead other places.
            for row in state.index.rows(batch: link.batch) {
                if dropped.contains(.init(namespace: row.namespace, value: row.value)) { retire(row, at: date) }
            }
            for key in keys { mirror(link, to: key, from: place, at: date) }
        }
        if info.query.subject != nil {
            keepChoice(WorkPlace(server: place.server, series: place.series, season: info.isFilm ? nil : 1), at: date)
        }
    }

    /// Repeats a link under an id that means the same season on any server. Never a split: it is about this place.
    private mutating func mirror(_ link: WorkAlias, to key: WorkIndex.Key, from place: WorkPlace, at date: Date) {
        let same = state.index.active(key).filter { !$0.isIdentity && $0.season == link.season && $0.episodes == link.episodes }
        if same.contains(where: { $0.batch == link.batch && $0.offset == link.offset }) { return }
        if link.origin == .manual {
            let home = WorkPlace(server: place.server, series: place.series, season: link.season)
            if state.index.isContested(key, link, at: home) { return }
        } else if let last = same.last(where: { $0.origin <= link.origin && state.index.speaks($0, for: place.server) }),
                  last.work == link.work, last.offset == link.offset {
            return
        }
        add(key, season: link.season, episodes: link.episodes, offset: link.offset, to: link.work, origin: link.origin,
            label: link.label, batch: link.batch, at: date)
    }

    /// Earlier versions let a saved link beat the server's id, and only the user can have made the two differ. So it is
    /// a correction, which can be undone like any other.
    mutating func keepChoice(_ place: WorkPlace, at date: Date) {
        let own = state.index.active(place.key).filter { !$0.isIdentity && $0.season == place.season }
        guard let saved = own.last(where: { $0.origin == .saved && $0.episodes == nil }),
              !own.contains(where: { $0.origin == .manual && $0.episodes == nil }),
              let server = state.index.reported(place), state.index.subject(saved) != server else { return }
        let label = state.index.places[place.whole]?.title ?? ""
        var batch: Int?
        // The season's own row first, then the parts found within it.
        for row in [saved] + own.filter({ $0.batch == saved.batch && $0.episodes != nil }) {
            batch = add(place.key, season: row.season, episodes: row.episodes, offset: row.offset, to: row.work,
                        origin: .manual, label: label.isEmpty ? row.label : label, batch: batch, at: date)
        }
        retire(batch: saved.batch, at: date)
        let kept = state.index.active(place.key).filter { $0.batch == batch }
        for key in state.index.query(place, episode: nil).linkKeys {
            for row in kept { mirror(row, to: key, from: place, at: date) }
        }
    }

    mutating func link(_ place: WorkPlace, subject: Int, origin: LinkOrigin, title: String?, seriesTitle: String?,
                       seriesIDs: [String: String], episodes: ClosedRange<Int>?, offset: Int, at date: Date) -> Bool {
        guard subject > 0, place.season != 0, !place.server.isEmpty, !place.series.isEmpty else { return false }
        var query = state.index.query(place, episode: nil)
        if !seriesIDs.isEmpty || seriesTitle != nil {
            query = WorkQuery(place: place, episode: nil, isFilm: query.isFilm, ids: seriesIDs.isEmpty ? query.ids : seriesIDs,
                              title: seriesTitle ?? query.title, year: query.year)
        }
        guard query.isFilm || place.season != nil else { return false }
        // A live-action show and its anime share a title. The subject is taken by a different show.
        if origin == .title, let id = state.index.work(subject: subject),
           let own = query.externalKeys.first(where: { $0.namespace == .tmdb }) {
            let taken = state.index.aliases(of: id).filter { $0.retired == nil && $0.namespace == .tmdb }
            guard taken.isEmpty || taken.contains(where: { $0.value == own.value }) else { return false }
        }
        learn(query, at: date)
        let name = seriesTitle ?? query.title
        let fallback = self.title(name, season: place.season)

        var origin = origin, batch: Int?
        if episodes != nil {
            // A part of a season goes with the link of the whole season.
            if let parent = state.index.link(query), parent.alias.row == 0, let known = query.subject {
                recordServer(query, subject: known, at: date)
            }
            if let parent = state.index.link(query), parent.alias.row != 0 { (origin, batch) = (parent.rank, parent.alias.batch) }
        }
        if origin == .saved, episodes == nil, let last = lastSaved(place) {
            // Taken in once. It may have been undone since.
            return state.index.subject(last) == subject
        }
        let target = work(subject: subject, title: title ?? fallback, year: nil, origin: origin, at: date)
        if let title { rename(subject: subject, title: title, year: nil) }

        let rows = state.index.active(place.key).filter { !$0.isIdentity && $0.season == place.season && $0.origin == origin }
        if episodes != nil {
            if rows.contains(where: {
                (batch == nil || $0.batch == batch) && $0.episodes == episodes && $0.offset == offset && $0.work == target
            }) {
                return true
            }
        } else if let last = rows.last(where: { $0.episodes == nil }) {
            if last.work == target, last.offset == offset { return true }
            switch origin {
            case .manual: break // kept below the new one, for undo
            case .server, .external: retire(batch: last.batch, at: date)
            case .saved, .title, .sameTitle: return false
            }
        }
        add(place.key, season: place.season, episodes: episodes, offset: offset, to: target, origin: origin, label: name,
            batch: batch, at: date)
        if let row = state.index.active(place.key).last {
            for key in query.linkKeys { mirror(row, to: key, from: place, at: date) }
        }
        if episodes == nil, origin == .server || origin == .saved { keepChoice(place, at: date) }
        return true
    }

    private mutating func recordServer(_ query: WorkQuery, subject: Int, at date: Date) {
        _ = link(query.place, subject: subject, origin: .server, title: nil, seriesTitle: query.title.isEmpty ? nil : query.title,
                 seriesIDs: query.ids, episodes: nil, offset: 0, at: date)
    }

    /// The newest one ever taken in, still valid or not.
    private func lastSaved(_ place: WorkPlace) -> WorkAlias? {
        state.index.aliases(place.key).last { $0.origin == .saved && !$0.isIdentity && $0.season == place.season && $0.episodes == nil }
    }

    /// `bangumi_map.json` is never written any more, so a different value there is an older version's newer choice.
    mutating func importSaved(_ place: WorkPlace, subject: Int, at date: Date) {
        guard subject > 0, place.season.map({ $0 > 0 }) != false else { return }
        if let last = lastSaved(place) {
            if state.index.subject(last) == subject { return }
            retire(batch: last.batch, at: date)
            // It had become a correction only because of the server's id: the newer choice replaces that too.
            if let kept = state.index.active(place.key).last(where: {
                $0.origin == .manual && !$0.isIdentity && $0.season == place.season && $0.episodes == nil
            }), kept.created == last.retired { retire(batch: kept.batch, at: date) }
        }
        let id = work(subject: subject, title: "", year: nil, origin: .saved, at: date)
        add(place.key, season: place.season, to: id, origin: .saved, label: state.index.places[place.whole]?.title, at: date)
        learn(state.index.query(place, episode: nil), at: date)
        keepChoice(place, at: date)
    }

    mutating func split(_ place: WorkPlace, at date: Date) -> WorkID? {
        guard !place.server.isEmpty, !place.series.isEmpty else { return nil }
        let query = state.index.query(place, episode: nil)
        let id = newWork(kind(query), title: query.title, year: query.year, at: date)
        add(place.key, season: place.season, to: id, origin: .manual, label: query.title, at: date)
        return id
    }

    /// `other`: nothing outside this Mac names it.
    private func kind(_ query: WorkQuery) -> Work.Kind {
        !query.isFilm ? .series : query.externalKeys.isEmpty ? .other : .film
    }

    /// Makes sure the work of `query` exists and carries every id known for it.
    mutating func ensure(_ query: WorkQuery, at date: Date) {
        learn(query, at: date)
        let query = state.index.settled(query)
        if let subject = query.subject { recordServer(query, subject: subject, at: date) }
        guard state.index.link(query) == nil else { return }
        if query.place.season == 0, state.index.resolve(query).subject != nil { return }

        let keys = query.externalKeys
        let current = state.index.identity(query.place.key)
        let match = state.index.resolve(query)
        let id = match.isStored ? match.work : newWork(kind(query), title: query.title, year: query.year, at: date)
        if var work = state.index.work(id), work.kind == .other, kind(query) == .film {
            work.kind = .film
            save(work)
        }
        for other in keys.compactMap(state.index.identity) + [current].compactMap({ $0 }) {
            let other = state.index.canonical(other)
            guard other != id else { continue }
            // What this place says about itself counts as much as what is known about the two works.
            let theirs = state.index.identityKeys(of: other)
            guard !WorkIndex.disagree(keys, theirs), !WorkIndex.disagree(state.index.identityKeys(of: id), theirs) else { continue }
            state.index.merge(other, into: id)
            state.revision += 1
            write("UPDATE works SET merged = ? WHERE id = ?", [.text(id.rawValue), .text(other.rawValue)])
        }
        // The server corrected an id. The other ids of this place were right and go with it, except one that another
        // place reports together with the wrong one.
        if let current, current != id {
            let wrong = Set(state.index.identityKeys(of: current)).subtracting(keys).filter { old in
                keys.contains { $0.namespace == old.namespace }
            }
            for key in wrong.isEmpty ? [] : keys where state.index.identity(key) == current && !state.index.conflicts(id, [key])
                && !state.index.isReported(key, with: wrong, besides: query.place.whole) {
                for old in state.index.active(key) where old.isIdentity { retire(old, at: date) }
            }
        }
        // Settings go by the work's oldest name, so the ids that also hold elsewhere come before the place.
        for key in keys where state.index.identity(key) == nil && !state.index.conflicts(id, [key]) {
            add(key, to: id, origin: .external, label: query.title, isIdentity: true, at: date)
        }
        if state.index.identity(query.place.key) != id {
            for old in state.index.active(query.place.key) where old.isIdentity { retire(old, at: date) }
            add(query.place.key, to: id, origin: .external, label: query.title, isIdentity: true, at: date)
        }
        // It may still have the title of a show that was mistaken for it.
        if !query.title.isEmpty, var work = state.index.work(id), work.title != query.title,
           !state.index.knownTitles(of: id).contains(work.title) {
            work.title = query.title
            work.year = query.year
            save(work)
        }
    }

    // MARK: Watched

    private mutating func put(_ fact: WatchFact, at spot: WatchSpot) {
        guard fact != WatchFact() else {
            state.set(nil, at: spot)
            write("DELETE FROM facts WHERE server = ? AND series = ? AND season = ? AND episode = ?",
                  [.text(spot.server), .text(spot.series), .int(spot.season ?? -1), .int(spot.episode ?? -1)])
            return
        }
        state.set(fact, at: spot)
        write("""
            INSERT OR REPLACE INTO facts(server, series, season, episode, watched, kind, marked, seen, played, cleared,
                                         position, duration, moved) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)
            """, [.text(spot.server), .text(spot.series), .int(spot.season ?? -1), .int(spot.episode ?? -1),
                  .int(fact.mark.map { $0.watched ? 1 : 0 }), fact.mark.map { .text($0.kind.rawValue) } ?? .null,
                  .date(fact.mark?.date), .int(fact.seen.map { $0.watched ? 1 : 0 }), .date(fact.seen?.lastPlayed),
                  .date(fact.seen?.cleared), fact.progress.map { .number($0.position) } ?? .null,
                  fact.progress.map { .number($0.duration) } ?? .null, .date(fact.progress?.date)])
    }

    /// false: a newer decision about this episode stands, wherever it was made.
    mutating func mark(_ spot: WatchSpot, _ unit: WatchUnit, _ watched: Bool, _ kind: WatchMark.Kind, at date: Date) -> Bool {
        state.refreshUnits()
        if let last = WorkState.decision(state.facts(unit)) {
            // Stored times lose their last digits. Two files of one episode are marked at the same instant.
            guard date > last.date.addingTimeInterval(kind == .history ? 0.001 : 0) || (date == last.date && kind == .manual)
            else { return false }
        }
        var fact = state.facts[spot] ?? WatchFact()
        fact.mark = WatchMark(watched: watched, kind: kind, date: date)
        put(fact, at: spot)
        return true
    }

    /// Emby and Jellyfin take their own mark back as soon as playback starts, so keep it. `isFresh` false: the item is an
    /// old copy, and what the server last showed counts instead.
    mutating func observe(_ item: MediaItem, isFresh: Bool, at date: Date) {
        guard let (spot, unit) = state.unit(item) else { return }
        let seen = state.facts[spot]?.seen
        guard isFresh ? item.user.played : seen?.watched == true else { return }
        state.refreshUnits()
        guard WorkState.decision(state.facts(unit)) == nil else { return }
        // A server clock running ahead must not outrank what the user does next.
        _ = mark(spot, unit, true, .observed, at: min((isFresh ? item.user.lastPlayed : seen?.lastPlayed) ?? date, date))
    }

    mutating func progress(_ item: MediaItem, _ progress: WatchProgress) {
        guard let (spot, _) = state.unit(item) else { return }
        var fact = state.facts[spot] ?? WatchFact()
        guard fact.progress.map({ $0.date <= progress.date }) ?? true else { return }
        fact.progress = progress
        put(fact, at: spot)
    }

    /// Unwatched and never touched is the normal case and not worth a row. Needs `refreshUnits`.
    func isNews(_ found: (spot: WatchSpot, unit: WatchUnit), watched: Bool) -> Bool {
        watched || state.facts[found.spot] != nil || !state.facts(found.unit).isEmpty
    }

    mutating func see(_ spot: WatchSpot, _ unit: WatchUnit, watched: Bool, lastPlayed: Date?, at date: Date) {
        state.refreshUnits()
        var fact = state.facts[spot] ?? WatchFact()
        let old = fact.seen
        fact.seen = WatchSeen(watched: watched, lastPlayed: lastPlayed, cleared: watched ? old?.cleared : date)
        // Seeing the same again is no news, unless it is the first time since a decision.
        if !watched, let old, !old.watched, let cleared = old.cleared,
           cleared > WorkState.decision(state.facts(unit))?.date ?? .distantPast { return }
        if fact.seen != old { put(fact, at: spot) }
    }

    mutating func forgetBangumi() {
        for (spot, fact) in state.facts where spot.server.isEmpty && fact.seen != nil {
            var fact = fact
            fact.seen = nil
            put(fact, at: spot)
        }
    }

    // MARK: Server writes

    /// `LocalShows` has no server that could be told: a row for it would wait for ever.
    mutating func enqueue(_ ref: ItemRef, _ watched: Bool, isContainer: Bool = false, at date: Date) {
        guard ref.serverId != LocalShows.serverId else { return }
        state.lastPending += 1
        set(PendingWatch(ref: ref, watched: watched, isContainer: isContainer, date: date, attempts: 0, revision: state.lastPending))
    }

    mutating func set(_ row: PendingWatch) {
        state.outbox[row.ref] = row
        write("""
            INSERT OR REPLACE INTO outbox(server, item, watched, whole, date, attempts, revision, user) VALUES (?,?,?,?,?,?,?,?)
            """, [.text(row.ref.serverId), .text(row.ref.itemId), .int(row.watched ? 1 : 0), .int(row.isContainer ? 1 : 0),
                  .date(row.date), .int(row.attempts), .int(row.revision), row.user.map { .text($0) } ?? .null])
    }

    mutating func dequeue(_ ref: ItemRef) {
        guard state.outbox.removeValue(forKey: ref) != nil else { return }
        write("DELETE FROM outbox WHERE server = ? AND item = ?", [.text(ref.serverId), .text(ref.itemId)])
    }

    mutating func setMeta(_ key: String, _ value: String) {
        guard state.meta[key] != value else { return }
        state.meta[key] = value
        write("INSERT OR REPLACE INTO meta(key, value) VALUES (?,?)", [.text(key), .text(value)])
    }
}

extension SQLiteFile.Value {
    static func int(_ value: Int?) -> Self { value.map { .number(Double($0)) } ?? .null }
    static func date(_ value: Date?) -> Self { value.map { .number($0.timeIntervalSince1970) } ?? .null }
}
