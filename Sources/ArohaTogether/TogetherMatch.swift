import ArohaBangumi
import Foundation
import ArohaCore

public struct TogetherCandidate: Sendable, Equatable { public let item: MediaItem; public let title: String; public let source: String }

/// How friends with different libraries tell that they watch the same episode.
@MainActor enum TogetherMatch {
    enum Found { case same(MediaItem), perhaps([TogetherCandidate]), none }

    // MARK: Describing

    static func media(for item: MediaItem) -> WatchMedia { media(for: item, in: .shared) }

    static func media(for item: MediaItem, in store: WorkStore) -> WatchMedia {
        let isEpisode = item.kind == .episode
        var bangumi: WatchMedia.Bangumi?
        // Season 0: a special goes with its show's first subject but has no number there.
        if let match = store.match(item), let subject = match.subject, match.season != 0,
           let number = isEpisode ? match.episode : 1, number > 0 {
            bangumi = .init(subject: subject, episode: number)
        }
        var tmdb: WatchMedia.TMDB?
        if isEpisode {
            if let season = item.parentIndex, let number = item.index, season >= 0, number >= 0,
               let id = item.seriesProviderIds.map(tmdbID) ?? learnedID(item, store) {
                tmdb = .tv(id: id, season: season, episode: number)
            }
        } else if item.kind == .movie || item.kind == .video, let id = tmdbID(item.providerIds) {
            tmdb = .movie(id: id)
        }
        return WatchMedia(title: isEpisode ? item.seriesTitle ?? item.title : item.title, episode: isEpisode ? item.index : nil,
                          bangumi: bangumi, tmdb: tmdb, duration: item.runtime)
    }

    private static func tmdbID(_ ids: [String: String]) -> Int? {
        ids.first { $0.key.lowercased() == "tmdb" }.flatMap { Int($0.value.trimmingCharacters(in: .whitespaces)) }
            .flatMap { $0 > 0 ? $0 : nil }
    }

    /// Lists such as "continue watching" carry no series ids; the index may have seen them before.
    private static func learnedID(_ item: MediaItem, _ store: WorkStore) -> Int? {
        let prefix = "tmdb:tv/"
        return store.settingKeys(for: item, perSeason: false).first { $0.hasPrefix(prefix) }
            .flatMap { Int($0.dropFirst(prefix.count)) }
    }

    // MARK: Files

    static func media(forFile url: URL) -> WatchMedia {
        let file = parse(url)
        return WatchMedia(title: file.title, episode: file.episode)
    }

    /// The copy of `media` next to a file the viewer chose by hand for `chosenFor`, an earlier episode of the room.
    /// File names are compared with that file's own name: the room's title is often in another language.
    nonisolated static func file(for media: WatchMedia, beside url: URL, chosenFor: WatchMedia) async -> URL? {
        let chosen = parse(url)
        guard sameRun(media, chosenFor), let wanted = media.episode, let own = chosen.episode else { return nil }
        // The file may count on across seasons where the room does not, or the other way round.
        let number = wanted + own - (chosenFor.episode ?? own)
        let name = BangumiLibraryIndex.norm(chosen.title)
        let folder = url.deletingLastPathComponent()
        let all = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                options: .skipsHiddenFiles)) ?? []
        // The listing resolves symbolic links. Viewing history goes by address, so answer under the one the viewer gave.
        let hits = all.compactMap { other -> URL? in
            guard !other.hasDirectoryPath, videoExtensions.contains(other.pathExtension.lowercased()) else { return nil }
            let file = parse(other)
            guard file.episode == number, file.season == chosen.season,
                  BangumiLibraryIndex.norm(file.title) == name else { return nil }
            return folder.appendingPathComponent(other.lastPathComponent)
        }
        if hits.count < 2 { return hits.first }
        let kind = version(of: url)
        let alike = hits.filter { version(of: $0) == kind }
        return alike.count == 1 ? alike[0] : nil
    }

    private nonisolated static let videoExtensions: Set = ["mkv", "mp4", "m4v", "mov", "avi", "ts", "m2ts", "wmv", "flv",
                                                           "webm", "mpg", "mpeg", "rmvb"]

    /// Whether numbers can be carried from one of the room's episodes to the other: the same show and season.
    private nonisolated static func sameRun(_ one: WatchMedia, _ other: WatchMedia) -> Bool {
        if case let .tv(id, season, _) = one.tmdb, case let .tv(otherID, otherSeason, _) = other.tmdb {
            return id == otherID && season == otherSeason
        }
        if let a = one.bangumi, let b = other.bangumi { return a.subject == b.subject }
        return BangumiLibraryIndex.norm(one.title) == BangumiLibraryIndex.norm(other.title)
    }

    /// Group tag and resolution, what tells two versions of one episode apart.
    private nonisolated static func version(of url: URL) -> [String] {
        let name = url.lastPathComponent.lowercased()
        let group = name.firstMatch(of: /^\s*[\[【]([^\]】]*)/).map { String($0.1) } ?? ""
        let height = name.firstMatch(of: /(2160|1080|720|480)p|\d{3,4}x(2160|1080|720|480)/)
            .map { String($0.1 ?? $0.2 ?? "") } ?? (name.contains("4k") ? "2160" : "")
        return [group, height]
    }

    private nonisolated static func parse(_ url: URL) -> (title: String, season: Int?, episode: Int?) {
        var name = url.deletingPathExtension().lastPathComponent
        if !name.contains(" ") { name = name.replacing(/[._]/, with: " ") }
        let tags = name.matches(of: /\[([^\]]*)\]|【([^】]*)】/).map { String($0.1 ?? $0.2 ?? "") }
        let plain = name.replacing(/\[[^\]]*\]|【[^】]*】|\([^)]*\)|（[^）]*）/, with: " ")
            .trimmingCharacters(in: .whitespaces)

        var title = plain
        var episode: Int?
        if let found = episodeMark(in: plain) {
            title = String(plain[..<found.start])
            episode = found.number
        } else if let at = tags.firstIndex(where: { $0.wholeMatch(of: /\d{1,3}(?:[vV]\d)?/) != nil }) {
            // [Group][Title][03][1080p]
            episode = Int(tags[at].prefix { $0.isNumber })
            if title.isEmpty, at > 0 { title = tags[at - 1] }
        } else if let mark = episodeMark(in: name) {
            // 【Title 第3话】
            title = String(name[..<mark.start].drop { "[【".contains($0) })
            episode = mark.number
        }
        if episode == nil, let cut = title.firstMatch(of: /(?i)\b(?:2160p|1080p|720p|480p|4k|web-?dl|webrip|bluray|bdrip|hdtv)\b/),
           cut.range.lowerBound > title.startIndex {
            title = String(title[..<cut.range.lowerBound]).replacing(/\s(?:19|20)\d\d\s*$/, with: "")
        }
        title = tidy(title)
        if title.isEmpty {
            var folder = url.deletingLastPathComponent()
            if folder.lastPathComponent.wholeMatch(of: /(?i)(?:season\s*\d+|s\d+|第.{1,3}季|specials)/) != nil {
                folder.deleteLastPathComponent()
            }
            title = tidy(folder.lastPathComponent.replacing(/\[[^\]]*\]|【[^】]*】|\([^)]*\)/, with: " "))
        }
        let season = name.firstMatch(of: /(?i)s(\d{1,2})\s?e\d/).flatMap { Int($0.1) }
        return (title.isEmpty ? url.deletingPathExtension().lastPathComponent : title, season, episode)
    }

    private nonisolated static func tidy(_ title: String) -> String {
        title.replacing(/\s+/, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -–_."))
    }

    /// Where the episode number starts and what it is.
    private nonisolated static func episodeMark(in name: String) -> (start: String.Index, number: Int)? {
        let patterns: [Regex<(Substring, Substring)>] = [
            /(?i)s\d{1,2}\s?e(\d{1,4})/,
            /第\s*(\d{1,4})\s*[话話集]/,
            /\s-\s*(\d{1,4})(?:[vV]\d)?(?![^\s\[【(（])/,
            /(?i)(?:^|[\s\[._-])(?:ep|e|#)\s?(\d{1,4})(?:v\d)?(?![a-z0-9])/,
            // A bare number needs two digits, so that "Toy Story 3" stays a film.
            /\s(\d{2,3})(?:[vV]\d)?\s*$/,
            /^(\d{1,4})(?:[vV]\d)?$/,
        ]
        for pattern in patterns {
            if let found = name.matches(of: pattern).last, let number = Int(found.1) { return (found.range.lowerBound, number) }
        }
        return nil
    }

    // MARK: Finding

    struct Server {
        let name: String
        let client: any MediaServerClient
        var id: String { client.account.id }
    }

    /// What `find` asks, so that tests can stand in for the servers and Bangumi.
    struct Library {
        var servers: [Server]
        var store: WorkStore
        /// The season that opening this subject's schedule card would lead to on one server.
        var scheduled: @MainActor (_ subject: Int, _ server: String) async -> (series: String, season: Int)?
        var chapters: @MainActor (_ subject: Int) async -> [BangumiChapter]
        var limit: Duration = .seconds(8)
        /// How long an answer by TMDB waits for one by Bangumi, which comes first.
        var grace: Duration = .seconds(1)

        @MainActor static var app: Library {
            var asked: Task<BangumiSubject?, Never>?
            var read: Task<[BangumiChapter], Never>?
            let manager = ServerManager.shared
            return Library(
                servers: manager.accounts.compactMap { account in
                    manager.client(account.id).map { Server(name: account.effectiveName, client: $0) }
                },
                store: .shared,
                scheduled: { subject, server in
                    let index = BangumiLibraryIndex.shared
                    await index.loadFromDiskAsync()
                    if index.entries.isEmpty { Task { await index.refresh() } }
                    let task = asked ?? Task {
                        if let known = BangumiStore.shared.watching.first(where: { $0.id == subject }) { return known }
                        return await BangumiStore.shared.api.subject(subject)
                    }
                    asked = task
                    guard let known = await task.value, !Task.isCancelled,
                          let hit = index.matches(known).first(where: { $0.serverId == server }),
                          let season = await index.season(for: hit, subject: known) else { return nil }
                    return (hit.series, season.number)
                },
                chapters: { subject in
                    let task = read ?? Task { await BangumiStore.shared.api.publicEpisodes(subject: subject)?.map(\.chapter) ?? [] }
                    read = task
                    return await task.value
                })
        }
    }

    private struct Ranked { let candidate: TogetherCandidate; let order: (Int, Int, Int) }

    private enum Event: Sendable {
        case byBangumi(MediaItem), byTMDB(MediaItem), byTitle([Ranked]), finished, graceOver
    }

    /// Cancellable; every server gets at most 8 s, and one that hangs does not hold up the rest.
    static func find(_ media: WatchMedia) async -> Found { await find(media, in: .app) }

    static func find(_ media: WatchMedia, in library: Library) async -> Found {
        guard !library.servers.isEmpty else { return .none }
        let (events, report) = AsyncStream.makeStream(of: Event.self)
        var tasks = library.servers.enumerated().map { order, server in
            Task {
                await ask(server, order: order, for: media, library, report)
                report.yield(.finished)
            }
        }
        // All start together, so one clock bounds each of them.
        tasks.append(Task {
            try? await Task.sleep(for: library.limit)
            report.finish()
        })
        defer { tasks.forEach { $0.cancel() } }

        var pending = library.servers.count
        var held: MediaItem?
        var titled: [Ranked] = []
        loop: for await event in events {
            switch event {
            case .byBangumi(let item):
                return .same(item)
            case .byTMDB(let item):
                if media.bangumi == nil { return .same(item) }
                guard held == nil else { continue }
                held = item
                tasks.append(Task {
                    try? await Task.sleep(for: library.grace)
                    report.yield(.graceOver)
                })
            case .byTitle(let found):
                titled += found
            case .finished:
                pending -= 1
                if pending == 0 { break loop }
            case .graceOver:
                break loop
            }
        }
        if Task.isCancelled { return .none }
        if let held { return .same(held) }
        return titled.isEmpty ? .none : .perhaps(titled.sorted { $0.order < $1.order }.map(\.candidate))
    }

    private static func ask(_ server: Server, order: Int, for media: WatchMedia, _ library: Library,
                            _ report: AsyncStream<Event>.Continuation) async {
        if let wanted = media.bangumi, let item = await copy(of: wanted, on: server, library) {
            report.yield(.byBangumi(item))
        } else if let wanted = media.tmdb, let item = await copy(of: wanted, titled: media.title, on: server) {
            report.yield(.byTMDB(item))
        } else if !Task.isCancelled {
            report.yield(.byTitle(await titled(media, on: server, order: order)))
        }
    }

    // MARK: By Bangumi

    private static func copy(of wanted: WatchMedia.Bangumi, on server: Server, _ library: Library) async -> MediaItem? {
        for place in library.store.places(subject: wanted.subject) where place.server == server.id {
            if Task.isCancelled { return nil }
            if let item = await episode(wanted, series: place.series, season: place.season, on: server, library) { return item }
        }
        guard !Task.isCancelled, let card = await library.scheduled(wanted.subject, server.id) else { return nil }
        return await episode(wanted, series: card.series, season: card.season, on: server, library)
    }

    /// The exact episode. `season` nil: the whole series, or a film.
    private static func episode(_ wanted: WatchMedia.Bangumi, series: String, season: Int?, on server: Server,
                                _ library: Library) async -> MediaItem? {
        // The link may be older than the library.
        if season == nil, let item = try? await server.client.item(series), item.kind != .series {
            return library.store.match(item)?.subject == wanted.subject ? item : nil
        }
        guard let all = try? await server.client.episodes(seriesId: series, seasonId: nil) else { return nil }
        let own: [(item: MediaItem, number: Int)] = all.compactMap { item in
            guard season.map({ item.parentIndex == $0 }) ?? (item.parentIndex != 0),
                  let match = library.store.match(item), match.subject == wanted.subject, match.season != 0,
                  let number = match.episode else { return nil }
            return (item, number)
        }
        if let exact = own.first(where: { $0.number == wanted.episode }) { return exact.item }
        guard !own.isEmpty else { return nil }
        // One side counts on from the season before (Bangumi's `sort`), the other starts at 1 (`ep`).
        let chapters = await library.chapters(wanted.subject).filter(\.isMain)
        let other: Int?
        if let chapter = chapters.first(where: { $0.ep == wanted.episode }) {
            other = chapter.sort.flatMap { Int(exactly: $0) }
        } else {
            other = chapters.first { $0.sort == Double(wanted.episode) }?.ep
        }
        return other.flatMap { number in own.first { $0.number == number }?.item }
    }

    // MARK: By TMDB

    private static func copy(of wanted: WatchMedia.TMDB, titled title: String, on server: Server) async -> MediaItem? {
        switch wanted {
        case .movie(let id):
            return await works(id, kind: .movie, titled: title, on: server).first
        case let .tv(id, season, number):
            for series in await works(id, kind: .series, titled: title, on: server) {
                if Task.isCancelled { return nil }
                let episodes = (try? await server.client.episodes(seriesId: series.ref.itemId, seasonId: nil)) ?? []
                if let hit = episodes.first(where: { $0.parentIndex == season && $0.index == number }) { return hit }
            }
            return nil
        }
    }

    /// Films or series with this TMDB id. Not every server can search by id: the title first, then the whole library,
    /// which may name it in another language.
    private static func works(_ id: Int, kind: ItemKind, titled title: String, on server: Server) async -> [MediaItem] {
        let named = ((try? await server.client.search(title, limit: 30)) ?? [])
            .filter { $0.kind == kind && tmdbID($0.providerIds) == id }
        if !named.isEmpty { return named }
        var out: [MediaItem] = []
        var start = 0
        while !Task.isCancelled {
            guard let page = try? await server.client.items(ItemQuery(kinds: [kind], start: start, limit: 500)) else { break }
            out += page.items.filter { $0.kind == kind && tmdbID($0.providerIds) == id }
            start += page.items.count
            if page.items.isEmpty || start >= page.total { break }
        }
        return out
    }

    // MARK: By title

    private static func titled(_ media: WatchMedia, on server: Server, order: Int) async -> [Ranked] {
        let wanted = BangumiLibraryIndex.seasonless(media.title)
        guard !wanted.key.isEmpty else { return [] }
        var season = wanted.season
        var tmdb: Int?
        if case let .tv(id, number, _) = media.tmdb {
            tmdb = id
            if season == nil || number == 0 { season = number }
        }
        let base = BangumiAPI.splitSeason(media.title).0
        let kind: ItemKind = media.episode == nil ? .movie : .series
        var seen: Set<String> = []
        var out: [Ranked] = []
        func add(_ item: MediaItem, _ title: String) {
            let gap = media.duration.flatMap { length in item.runtime.map { abs($0 - length) > 30 ? 1 : 0 } } ?? 0
            out.append(Ranked(candidate: TogetherCandidate(item: item, title: title, source: server.name),
                              order: (gap, order, item.parentIndex ?? 0)))
        }
        for term in base == media.title ? [media.title] : [media.title, base] {
            guard !Task.isCancelled, let found = try? await server.client.search(term, limit: 30) else { continue }
            for work in found where work.kind == kind && seen.insert(work.ref.itemId).inserted {
                let names = [work.title, work.originalTitle ?? ""].map(BangumiLibraryIndex.seasonless)
                guard names.contains(where: { $0.key == wanted.key }) else { continue }
                guard let number = media.episode else {
                    add(work, work.title)
                    continue
                }
                // A series of its own for one season, as Bangumi counts them.
                let mark = BangumiLibraryIndex.seasonless(work.title).season
                if let mark, let season, mark != season { continue }
                // The ids name this very show, so the numbers did: the episode is not in it.
                if let tmdb, tmdbID(work.providerIds) == tmdb { continue }
                let episodes = (try? await server.client.episodes(seriesId: work.ref.itemId, seasonId: nil)) ?? []
                for episode in episodes where episode.index == number {
                    let own = episode.parentIndex ?? 1
                    guard mark != nil ? own != 0 : season.map({ own == $0 }) ?? (own != 0) else { continue }
                    add(episode, "\(work.title) \(own > 1 ? "第 \(own) 季" : "")第 \(number) 集")
                }
            }
        }
        return out
    }
}
