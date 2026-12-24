import Foundation

/// All matching logic, as a value: resolving never writes. `WorkStore` keeps it on disk.
public struct WorkIndex: Sendable {
    struct Key: Hashable, Sendable {
        let namespace: WorkAlias.Namespace
        let value: String
        var text: String { "\(namespace.rawValue):\(value)" }
    }

    /// What a server last said about a series or film. Records only keep their place; the ids come from here.
    struct Place: Hashable, Sendable {
        var isFilm: Bool
        var title: String
        var year: Int?
        var ids: [String: String]

        var query: WorkQuery {
            WorkQuery(place: WorkPlace(server: "", series: "", season: isFilm ? nil : 1), episode: nil, isFilm: isFilm,
                      ids: ids, title: title, year: year)
        }
    }

    public static let empty = WorkIndex()

    private(set) var works: [WorkID: Work] = [:]
    private(set) var places: [WorkPlace: Place] = [:] // season always nil
    private var merged: [WorkID: WorkID] = [:]
    private var aliases: [Key: [WorkAlias]] = [:]     // oldest first, retired ones included
    private var keys: [WorkID: Set<Key>] = [:]        // of canonical works
    private var batches: [Int: (keys: Set<Key>, origin: LinkOrigin)] = [:]
    private var titles: [String: Set<WorkPlace>] = [:]
    private var sharing: [Key: Set<WorkPlace>] = [:]  // places by TMDB, TVDB and Bangumi id

    // MARK: Lookups

    public func work(_ id: WorkID) -> Work? { works[canonical(id)] }

    /// Works found to be the same point to the one that stays.
    func canonical(_ id: WorkID) -> WorkID {
        var id = id
        while let next = merged[id] { id = next }
        return id
    }

    func aliases(_ key: Key) -> [WorkAlias] { aliases[key] ?? [] }
    func active(_ key: Key) -> [WorkAlias] { aliases(key).filter { $0.retired == nil } }

    func aliases(of id: WorkID) -> [WorkAlias] {
        let id = canonical(id)
        return (keys[id] ?? []).flatMap { aliases($0) }.filter { canonical($0.work) == id }.sorted { $0.row < $1.row }
    }

    /// What one operation wrote, as far as it still counts.
    func rows(batch: Int) -> [WorkAlias] { (batches[batch]?.keys ?? []).flatMap { active($0) }.filter { $0.batch == batch } }

    func identity(_ key: Key) -> WorkID? { active(key).last(where: \.isIdentity).map { canonical($0.work) } }

    func work(subject: Int) -> WorkID? { identity(Key(namespace: .bangumi, value: String(subject))) }

    func subject(of id: WorkID) -> Int? {
        keys[canonical(id)]?.first { $0.namespace == .bangumi }.flatMap { Int($0.value) }
    }

    /// The ids that name this whole show or film outside a server.
    func identityKeys(of id: WorkID) -> [Key] {
        aliases(of: id).filter { $0.isIdentity && $0.retired == nil && $0.namespace != .server }
            .map { Key(namespace: $0.namespace, value: $0.value) }
    }

    /// Both name something in the same namespace, and not the same: two shows, not one.
    static func disagree(_ one: [Key], _ other: [Key]) -> Bool {
        Set(one.map(\.namespace)).contains { space in
            let own = one.filter { $0.namespace == space }, theirs = other.filter { $0.namespace == space }
            return !theirs.isEmpty && Set(own).isDisjoint(with: theirs)
        }
    }

    func conflicts(_ id: WorkID, _ wanted: [Key]) -> Bool { Self.disagree(wanted, identityKeys(of: id)) }

    /// Another place names `key` and one of `others` as the same show.
    func isReported(_ key: Key, with others: Set<Key>, besides place: WorkPlace) -> Bool {
        (sharing[key] ?? []).contains { home in
            home != place && places[home].map { !others.isDisjoint(with: $0.query.externalKeys) } == true
        }
    }

    /// What the places that are this show or film call it now.
    func knownTitles(of id: WorkID) -> [String] {
        aliases(of: id).filter { $0.isIdentity && $0.retired == nil }.compactMap { $0.place.flatMap { places[$0.whole]?.title } }
    }

    /// A TVDB id on two shows that TMDB tells apart is wrong on one of them. It must not lend links from one to the other.
    private func isForeign(_ alias: WorkAlias, to query: WorkQuery) -> Bool {
        guard alias.namespace != .tmdb, let own = query.externalKeys.first(where: { $0.namespace == .tmdb }) else { return false }
        let named = aliases(of: alias.work).filter { $0.retired == nil && $0.namespace == .tmdb }
        return !named.isEmpty && !named.contains { $0.value == own.value }
    }

    func subject(_ alias: WorkAlias) -> Int? {
        subject(of: alias.work) ?? (alias.namespace == .bangumi ? Int(alias.value) : nil)
    }

    /// One whole season of the same series.
    func season(_ number: Int, of query: WorkQuery) -> WorkQuery {
        WorkQuery(place: WorkPlace(server: query.place.server, series: query.place.series, season: number), episode: nil,
                  isFilm: false, ids: query.ids, seasonSubject: number == query.place.season ? query.seasonSubject : nil,
                  title: query.title, year: nil)
    }

    /// How much a correction made elsewhere for the same TMDB or TVDB season counts here. A wrong id is a usual reason
    /// for a wrong match, so it is only a correction for a series of the same title, and nothing for another one.
    private func rank(_ alias: WorkAlias, for query: WorkQuery) -> LinkOrigin? {
        guard alias.origin == .manual else { return max(.external, alias.origin) }
        let known = places[query.place.whole]?.title ?? "", title = Self.fold(known.isEmpty ? query.title : known)
        let label = Self.fold(alias.label ?? "")
        guard !title.isEmpty, !label.isEmpty else { return .external }
        return title == label ? .manual : nil
    }

    /// The correction that counts for this place: its own latest one, else one made elsewhere, so it survives a rebuilt
    /// library.
    func correction(_ place: WorkPlace) -> WorkAlias? {
        func latest(_ key: Key) -> WorkAlias? {
            active(key).last { $0.origin == .manual && !$0.isIdentity && $0.season == place.season && $0.episodes == nil }
        }
        if let own = latest(place.key) { return own }
        let query = self.query(place, episode: nil)
        return query.linkKeys.compactMap { latest($0) }.filter { rank($0, for: query) == .manual && !isForeign($0, to: query) }
            .max { $0.batch < $1.batch }
    }

    /// What the server itself says this season or film is.
    func reported(_ place: WorkPlace) -> Int? {
        active(place.key).last { $0.origin == .server && !$0.isIdentity && $0.season == place.season && $0.episodes == nil }
            .flatMap { subject($0) } ?? query(place, episode: nil).subject
    }

    /// Some episodes of this season may be linked elsewhere than the rest.
    func hasParts(_ query: WorkQuery) -> Bool {
        ([query.place.key] + query.linkKeys).contains { active($0).contains { $0.episodes != nil } }
    }

    /// The place this automatic link comes from has been corrected to another subject since. It no longer speaks for others.
    private func isWithdrawn(_ alias: WorkAlias) -> Bool {
        guard alias.origin != .manual,
              let source = rows(batch: alias.batch).first(where: { $0.row == alias.batch && $0.namespace == .server }) else { return false }
        let correction = active(Key(namespace: .server, value: source.value)).last {
            $0.origin == .manual && !$0.isIdentity && $0.season == source.season && $0.episodes == nil
        }
        return correction.map { subject($0) != nil && canonical($0.work) != canonical(source.work) } ?? false
    }

    /// A range within the season's own subject is how one library counts, and another may start at 1. It holds for the
    /// server it was made on only, so also after that library is rebuilt.
    func speaks(_ alias: WorkAlias, for server: String) -> Bool {
        guard alias.episodes != nil else { return true }
        let batch = rows(batch: alias.batch).filter { !$0.isIdentity && $0.season == alias.season }
        let made = batch.filter { $0.episodes == alias.episodes && $0.offset == alias.offset }.compactMap(\.place)
        let whole = batch.first { $0.episodes == nil } ?? made.first.flatMap { link(query($0, episode: nil))?.alias }
        guard let whole, canonical(whole.work) == canonical(alias.work) else { return true }
        return made.contains { $0.server == server }
    }

    /// Another place with this id has evidence of its own that it is something else again. Such an id can't carry a
    /// correction to other places: it is probably what was wrong.
    func isContested(_ key: Key, _ correction: WorkAlias, at place: WorkPlace) -> Bool {
        var fine = Set(active(place.key).filter { $0.origin == .manual && $0.season == place.season }.compactMap { subject($0) })
        if let before = link(self.query(place, episode: nil), corrected: false).flatMap({ subject($0.alias) }) { fine.insert(before) }
        if let now = subject(correction) { fine.insert(now) }
        return (sharing[key] ?? []).contains { home in
            let other = self.query(WorkPlace(server: home.server, series: home.series, season: place.season), episode: nil)
            guard home != place.whole, let found = link(other, borrowed: false).flatMap({ subject($0.alias) }) else { return false }
            return !fine.contains(found)
        }
    }

    /// The link deciding `query`, and its rank here. nil: no season or film link applies, the whole show counts.
    /// `corrected` false: as if nothing had been corrected. `borrowed` false: only what this place itself says.
    func link(_ query: WorkQuery, corrected: Bool = true, borrowed: Bool = true) -> (alias: WorkAlias, rank: LinkOrigin)? {
        var best: (alias: WorkAlias, rank: LinkOrigin, order: [Int])?
        let here = active(query.place.key), own = Set(here.filter { $0.episodes == nil }.map(\.batch))
        func consider(_ alias: WorkAlias, _ rank: LinkOrigin) {
            guard !alias.isIdentity, corrected || rank != .manual, alias.season == nil || alias.season == query.place.season,
                  alias.covers(query.episode) else { return }
            // A correction made here comes before one made elsewhere. Links borrowed from another server are equal in
            // rank: the one with the better origin there, then the newest. Within one operation the narrowest row.
            let order = [rank.rawValue, rank == .manual && !own.contains(alias.batch) ? 1 : 0,
                         (batches[alias.batch]?.origin ?? alias.origin).rawValue, -alias.batch,
                         (alias.episodes == nil ? 2 : 0) + (alias.season == nil ? 1 : 0), -alias.row]
            if let best, !order.lexicographicallyPrecedes(best.order) { return }
            best = (alias, rank, order)
        }
        for alias in here { consider(alias, alias.origin) }
        for key in borrowed ? query.linkKeys : [] {
            for alias in active(key) where alias.covers(query.episode) && !(corrected && isWithdrawn(alias))
                && !isForeign(alias, to: query) && speaks(alias, for: query.place.server) {
                if let rank = rank(alias, for: query) { consider(alias, rank) }
            }
        }
        // The Bangumi id the server reports right now replaces what it said before, but not a range found within it.
        // A saved link that differs from it is the user's own choice.
        if let subject = query.subject {
            let work = self.work(subject: subject) ?? WorkID(rawValue: "bangumi:\(subject)")
            let stands = best.map {
                let isSame = canonical($0.alias.work) == work
                return $0.rank < .server || ($0.rank == .server && ($0.alias.episodes != nil || isSame)) || ($0.rank == .saved && !isSame)
            } ?? false
            if !stands {
                return (WorkAlias(namespace: .bangumi, value: String(subject), season: query.place.season, episodes: nil,
                                  offset: 0, work: work, origin: .server, created: .distantPast, retired: nil, label: nil,
                                  row: 0, batch: 0, isIdentity: false), .server)
            }
        }
        return best.map { ($0.alias, $0.rank) }
    }

    // MARK: Resolving

    public func resolve(_ query: WorkQuery) -> WorkMatch { match(completed(query)) }

    /// For statistics: also groups records that carry no server identity.
    public func resolve(_ media: ViewingMedia) -> WorkMatch {
        if let query = WorkQuery(media) { return match(settled(query)) }
        if let same = sameTitle(media) { return same }
        let key: String
        if let series = media.seriesID, !series.isEmpty { key = "series:\(series)" }
        else if media.kind == ItemKind.episode.rawValue, let title = media.seriesTitle, !title.isEmpty { key = "title:\(title)" }
        else { key = "item:\(media.id)" }
        return WorkMatch(work: WorkID(rawValue: key), season: media.season, episode: media.episode, origin: .sameTitle,
                         subject: nil, isStored: false)
    }

    /// What the caller lacks, an earlier look at the same series may know.
    func completed(_ query: WorkQuery) -> WorkQuery {
        query.ids.isEmpty ? settled(query) : query
    }

    /// A record is a snapshot. Its server may have been corrected since, so what is known now goes first.
    func settled(_ query: WorkQuery) -> WorkQuery {
        guard let known = places[query.place.whole] else { return query }
        return WorkQuery(place: query.place, episode: query.episode, isFilm: query.isFilm,
                         ids: known.ids.isEmpty ? query.ids : known.ids, seasonSubject: query.seasonSubject,
                         title: known.title.isEmpty ? query.title : known.title, year: known.year ?? query.year)
    }

    func query(_ place: WorkPlace, episode: Int?) -> WorkQuery {
        let known = places[place.whole]
        return WorkQuery(place: place, episode: episode, isFilm: known?.isFilm ?? (place.season == nil && episode == nil),
                         ids: known?.ids ?? [:], title: known?.title ?? "", year: known?.year)
    }

    private func match(_ query: WorkQuery) -> WorkMatch {
        if let found = link(query) {
            let id = canonical(found.alias.work)
            return WorkMatch(work: id, season: found.alias.season == nil ? query.place.season : nil,
                             episode: query.episode.map { $0 - found.alias.offset }, origin: found.rank,
                             subject: subject(of: id) ?? (found.alias.namespace == .bangumi ? Int(found.alias.value) : nil),
                             isStored: works[id] != nil)
        }
        // Specials go with the first season's subject. They have no chapter number there.
        if query.place.season == 0 {
            let first = season(1, of: query)
            if link(first) != nil {
                let found = match(first)
                if found.subject != nil {
                    return WorkMatch(work: found.work, season: 0, episode: query.episode, origin: found.origin,
                                     subject: found.subject, isStored: found.isStored)
                }
            }
        }
        let known = show(query)
        return WorkMatch(work: known ?? WorkID(rawValue: (query.externalKeys.first ?? query.place.key).text),
                         season: query.place.season, episode: query.episode, origin: .external, subject: nil,
                         isStored: known != nil)
    }

    /// The stored work of the whole show or film. TMDB decides; any other id only where nothing contradicts it.
    private func show(_ query: WorkQuery) -> WorkID? {
        let keys = query.externalKeys
        for key in keys {
            if let id = identity(key), key.namespace == .tmdb || !conflicts(id, keys) { return id }
        }
        return identity(query.place.key).flatMap { conflicts($0, keys) ? nil : $0 }
    }

    /// Only when the title means one work here. Two shows of one name stay apart. A download has its subject and is never
    /// what such a record is about; with one season of a show it would make two works of the others.
    private func sameTitle(_ media: ViewingMedia) -> WorkMatch? {
        let film = media.kind == ItemKind.movie.rawValue
        guard film || media.kind == ItemKind.episode.rawValue, let title = film ? media.title : media.seriesTitle,
              let candidates = titles[Self.fold(title)] else { return nil }
        let found = candidates.filter { $0.server != LocalShows.serverId && places[$0]?.isFilm == film }.map { place in
            match(query(WorkPlace(server: place.server, series: place.series, season: film ? nil : media.season),
                        episode: film ? nil : media.episode))
        }
        guard Set(found.map(\.work)).count == 1, let match = found.first else { return nil }
        return WorkMatch(work: match.work, season: match.season, episode: match.episode, origin: .sameTitle,
                         subject: match.subject, isStored: match.isStored)
    }

    /// This season of the shows of that title on media servers, where it has no subject so far. What the user corrected
    /// or split off is settled.
    func unlinked(title: String, season: Int) -> [WorkPlace] {
        (titles[Self.fold(title)] ?? []).filter { $0.server != LocalShows.serverId && places[$0]?.isFilm == false }
            .map { WorkPlace(server: $0.server, series: $0.series, season: season) }
            .filter { correction($0) == nil && match(query($0, episode: nil)).subject == nil }
    }

    private static func fold(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    /// Every place that resolves to this subject right now, also when only a part of its season does. A series is listed
    /// by its own link; what others say about its ids only counts when it has none.
    func places(subject: Int) -> [WorkPlace] {
        func holds(_ place: WorkPlace, _ episode: Int?) -> Bool { match(query(place, episode: episode)).subject == subject }
        var found = Set<WorkPlace>()
        for home in sharing[Key(namespace: .bangumi, value: String(subject))] ?? [] {
            let place = WorkPlace(server: home.server, series: home.series, season: places[home]?.isFilm == true ? nil : 1)
            if holds(place, nil) { found.insert(place) }
        }
        let links = work(subject: subject).map { aliases(of: $0) }?.filter { $0.retired == nil && !$0.isIdentity } ?? []
        for link in links {
            if let place = link.place, holds(place, link.episodes?.lowerBound) { found.insert(place) }
        }
        var settled = Set(found.map(\.whole))
        // Whole seasons before parts of one.
        for part in [false, true] {
            var borrowed = Set<WorkPlace>()
            for link in links where link.namespace != .server && (link.episodes != nil) == part {
                for home in sharing[Key(namespace: link.namespace, value: link.value)] ?? [] where !settled.contains(home) {
                    let place = WorkPlace(server: home.server, series: home.series, season: link.season)
                    if holds(place, link.episodes?.lowerBound) { borrowed.insert(place) }
                }
            }
            found.formUnion(borrowed)
            settled.formUnion(borrowed.map(\.whole))
        }
        return found.sorted { ($0.server, $0.series, $0.season ?? 0) < ($1.server, $1.series, $1.season ?? 0) }
    }

    // MARK: Settings

    /// Names a setting can be stored under, the one to write first. They are ids, not a work's own number, so what was
    /// stored before a work existed, or before a better id was known, is found again. `legacy` is the caller's old name
    /// for the whole series: a season split off by hand must neither read nor clear it.
    func settingKeys(_ query: WorkQuery, perSeason: Bool, legacy: String? = nil) -> [String] {
        let query = completed(query), place = query.place
        let own = link(query), found = match(query)
        let isSplit = own.map { self.isSplit($0) } ?? false
        // Part of a season: what was stored for the season as a whole is mostly about its other part.
        let isPart = own?.alias.episodes != nil
        // An id that names a different show here is wrong for this one, and what is stored under it belongs to the other.
        let shown = self.show(query)
        let ids = query.externalKeys.filter { key in
            identity(key).map { $0 == shown || !conflicts($0, query.externalKeys) } ?? true
        }
        let show = (shown.map { names($0) } ?? []) + ids + [place.key]
        func numbered(_ name: String, _ season: Int?) -> String { perSeason ? season.map { "\(name)#\($0)" } ?? name : name }

        var out = own != nil || found.subject != nil
            ? [numbered(name(found.work, found.subject), found.season)] : [numbered(show[0].text, place.season)]
        // What this place was taken for before, unless other places used that name: their settings must not turn up here.
        for old in isPart ? [] : aliases(place.key).reversed() where old.episodes == nil && canonical(old.work) != found.work {
            if old.isIdentity {
                guard old.retired != nil, perSeason || query.isFilm || !isSplit, isOnly(old.work, at: place) else { continue }
                out += names(old.work).map { numbered($0.text, place.season) }
            } else if old.season == nil || old.season == place.season, isOnly(old.work, at: place) {
                out.append(numbered(name(old.work, subject(of: old.work)), old.season == nil ? place.season : nil))
            }
        }
        if perSeason || query.isFilm {
            if !isPart { out += show.filter { !isSplit || isOnly($0, at: place) }.map { numbered($0.text, place.season) } }
        } else if !isSplit {
            // One choice covers a series, though each anime season is a work of its own.
            out += siblings(query) + show.map(\.text)
        }
        if let legacy, perSeason || query.isFilm || !isSplit { out.append(legacy) }
        var seen = Set<String>()
        return out.filter { seen.insert($0).inserted }
    }

    /// The works of the other seasons, nearest first.
    private func siblings(_ query: WorkQuery) -> [String] {
        let here = query.place.season ?? 1
        let rows = ([query.place.key] + query.externalKeys).flatMap { active($0) }.filter { !$0.isIdentity }
        let seasons = Set(rows.compactMap(\.season) + [1, here]).sorted { (abs($0 - here), $0) < (abs($1 - here), $1) }
        return seasons.flatMap { number -> [String] in
            let whole = season(number, of: query)
            let parts = Set(rows.filter { $0.season == number }.compactMap(\.episodes?.lowerBound)).sorted().map {
                WorkQuery(place: whole.place, episode: $0, isFilm: false, ids: query.ids, title: query.title, year: nil)
            }
            return ([whole] + parts).compactMap { part in
                guard let found = link(part), !isSplit(found) else { return nil }
                return name(found.alias.work, subject(found.alias))
            }
        }
    }

    /// Split off by hand: it keeps to itself. A season corrected to another subject still belongs to its series here.
    private func isSplit(_ link: (alias: WorkAlias, rank: LinkOrigin)) -> Bool {
        link.rank == .manual && subject(link.alias) == nil
    }

    private func name(_ work: WorkID, _ subject: Int?) -> String {
        subject.map { "bangumi:\($0)" } ?? "work:\(canonical(work).rawValue)"
    }

    /// The ids of a whole show or film. Oldest first, so the first one stays the same; those of merged works last, and
    /// none that names another show by now.
    private func names(_ id: WorkID) -> [Key] {
        let id = canonical(id), own = aliases(of: id).filter(\.isIdentity)
        return (own.filter { $0.work == id } + own.filter { $0.work != id }).map { Key(namespace: $0.namespace, value: $0.value) }
            .filter { identity($0).map { $0 == id } ?? true }
    }

    /// No other show or film goes by this name.
    private func isOnly(_ key: Key, at place: WorkPlace) -> Bool {
        key.namespace == .server ? key == place.key : sharing[key]?.isSubset(of: [place.whole]) ?? true
    }

    /// Nothing but this place was ever taken for that work.
    private func isOnly(_ work: WorkID, at place: WorkPlace) -> Bool {
        aliases(of: work).allSatisfy { alias in
            let key = Key(namespace: alias.namespace, value: alias.value)
            guard isOnly(key, at: place) else { return false }
            switch alias.namespace {
            case .server: return alias.isIdentity || alias.season == nil || alias.season == place.season
            // The series' own Bangumi id speaks for its first season.
            case .bangumi: return place.season == nil || place.season == 1 || sharing[key]?.contains(place.whole) != true
            default: return true
            }
        }
    }

    // MARK: Changes (WorkStore only)

    mutating func put(_ work: Work) { works[work.id] = work }

    mutating func merge(_ id: WorkID, into target: WorkID) {
        merged[id] = target
        keys[target, default: []].formUnion(keys.removeValue(forKey: id) ?? [])
    }

    mutating func put(_ alias: WorkAlias) {
        let key = Key(namespace: alias.namespace, value: alias.value)
        aliases[key, default: []].append(alias)
        keys[canonical(alias.work), default: []].insert(key)
        let batch = batches[alias.batch]
        batches[alias.batch] = ((batch?.keys ?? []).union([key]), min(batch?.origin ?? alias.origin, alias.origin))
    }

    mutating func retire(_ alias: WorkAlias, at date: Date) {
        let key = Key(namespace: alias.namespace, value: alias.value)
        guard let i = aliases[key]?.firstIndex(where: { $0.row == alias.row }) else { return }
        aliases[key]?[i].retired = date
    }

    mutating func put(_ info: Place, at place: WorkPlace) {
        if let old = places[place] {
            titles[Self.fold(old.title)]?.remove(place)
            for key in Self.shared(old) { sharing[key]?.remove(place) }
        }
        places[place] = info
        if !info.title.isEmpty { titles[Self.fold(info.title), default: []].insert(place) }
        for key in Self.shared(info) { sharing[key, default: []].insert(place) }
    }

    private static func shared(_ info: Place) -> [Key] {
        let query = info.query
        return query.externalKeys + (query.subject.map { [Key(namespace: .bangumi, value: String($0))] } ?? [])
    }
}
