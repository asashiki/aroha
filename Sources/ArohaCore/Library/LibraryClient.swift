import Foundation

/// A library's index and what is made of it. Everything that takes long happens here, off the main thread.
actor LibraryBook {
    private let file: URL, keptFile: URL, isAnime: Bool
    private var known: (index: LibraryIndex, shelf: LibraryShelf)?
    /// The library was removed or got another address. Whatever still runs writes nothing any more.
    private(set) var isClosed = false
    func close() { isClosed = true }

    init(_ home: URL, isAnime: Bool) {
        self.isAnime = isAnime
        file = home.appendingPathComponent("index.json")
        keptFile = home.appendingPathComponent("kept.json")
    }

    func read() -> (index: LibraryIndex, shelf: LibraryShelf) {
        if let known { return known }
        var index = LibraryIndex()
        if let data = try? Data(contentsOf: file) {
            do { index = try JSONDecoder().decode(LibraryIndex.self, from: data) } catch {
                Log.warn("library", "the index can't be read, scanning again: \(error.localizedDescription)")
            }
        }
        if let data = try? Data(contentsOf: keptFile) {
            do { index.kept = try JSONDecoder().decode(LibraryKept.self, from: data) } catch {
                // Never written over: it holds what the user decided.
                Log.error("library", "the decisions can't be read: \(error.localizedDescription)")
                try? FileManager.default.moveItem(at: keptFile, to: keptFile.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            }
        }
        let found = (index, LibraryShelf(index, isAnime: isAnime))
        known = found
        return found
    }

    /// For what has to agree with the index as it is now: no change comes in between.
    func withCurrent(_ work: @Sendable (LibraryIndex, LibraryShelf) -> Void) {
        guard !isClosed else { return }
        let (index, shelf) = read()
        work(index, shelf)
    }

    @discardableResult
    func change(_ work: @Sendable (inout LibraryIndex) -> Void) -> (index: LibraryIndex, shelf: LibraryShelf) {
        let old = read().index
        var index = old
        work(&index)
        let found = (index, LibraryShelf(index, isAnime: isAnime))
        known = found
        guard !isClosed else { return found }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // First: no file is shown under an id that isn't written down.
            if index.kept != old.kept { try JSONEncoder().encode(index.kept).write(to: keptFile, options: .atomic) }
            try JSONEncoder().encode(index).write(to: file, options: .atomic)
        } catch { Log.warn("library", "the index can't be saved: \(error.localizedDescription)") }
        return found
    }
}

extension LibraryBook {
    /// Changes nothing about shows and films, so they aren't put together again.
    func setFavorite(_ id: String, _ favorite: Bool) throws {
        var found = read()
        if favorite { found.index.favorites.insert(id) } else { found.index.favorites.remove(id) }
        guard !isClosed else { return }
        try FileManager.default.createDirectory(at: keptFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(found.index.kept).write(to: keptFile, options: .atomic)
        known = found
    }
}

/// Files on a disk, a share or a WebDAV address as a media server. What it holds comes from the index, so it can be looked
/// at while the source is away. Positions and marks are in `WorkStore` alone.
final class LibraryClient: MediaServerClient, @unchecked Sendable {
    let account: ServerAccount
    let files: any LibraryFiles
    let book: LibraryBook
    private let home: URL, store: WorkStore, matcher: LibraryMatcher, downloads: LocalShows

    init(account: ServerAccount, files: any LibraryFiles, home: URL, store: WorkStore, lookup: any LibraryLookup, downloads: LocalShows = .shared) {
        self.account = account; self.files = files; self.home = home; self.store = store; self.downloads = downloads
        book = LibraryBook(home, isAnime: Self.isAnime(account))
        matcher = LibraryMatcher(lookup: lookup)
    }

    /// nil when the address can't be one.
    convenience init?(_ account: ServerAccount, password: String) {
        guard let files = Self.files(account, password: password) else { return nil }
        self.init(account: account, files: files, home: Self.home(account.id), store: .shared, lookup: LibraryBangumi.shared)
    }

    static func home(_ id: String) -> URL { ArohaPaths.appSupport.appendingPathComponent("Library/\(id)", isDirectory: true) }

    /// Whether the source's own folder says so, as one inside it would: 「番剧」, "Anime". The name of a host says nothing.
    static func isAnime(_ account: ServerAccount) -> Bool {
        let address = account.kind == .folder ? URL(fileURLWithPath: account.url, isDirectory: true) : URL(string: account.url)
        return LibraryName.animeFolder.matches(address?.lastPathComponent ?? "")
    }

    static func files(_ account: ServerAccount, password: String) -> (any LibraryFiles)? {
        switch account.kind {
        case .folder: return FolderFiles(folder: URL(fileURLWithPath: account.url, isDirectory: true))
        case .webdav: return WebDAVFiles(address: account.url, user: account.userName ?? "", password: password)
        case .smb:
            #if os(macOS)
            guard let address = ShareMount.Address(url: account.url) else { return nil }
            let mount = ShareMount(address, user: account.userName ?? "", password: password)
            return FolderFiles { try await mount.folder() }
            #else
            return nil
            #endif
        default: return nil
        }
    }

    // MARK: Items

    private func ref(_ id: String) -> ItemRef { ItemRef(serverId: account.id, itemId: id) }

    private static func picture(_ image: String?, _ subject: Int?) -> [ImageKind: String] {
        (image.map { "img-" + $0 } ?? subject.map { "bgm\($0)" }).map { [.primary: $0] } ?? [:]
    }

    private func item(_ show: LibraryShelf.Show, _ index: LibraryIndex) -> MediaItem {
        var item = MediaItem(ref: ref(show.id), kind: .series, title: show.title)
        let subject = show.seasons.lazy.compactMap { index.match($0.key)?.subject }.first
        item.images = Self.picture(show.image, subject)
        item.childCount = show.seasons.count
        item.year = show.year
        item.dateAdded = show.added
        return item
    }

    private func item(_ season: LibraryShelf.Season, of show: LibraryShelf.Show, _ index: LibraryIndex) -> MediaItem {
        var item = MediaItem(ref: ref("\(show.id)-\(season.number)"), kind: .season, title: season.number == 0 ? "特别篇" : "第 \(season.number) 季")
        item.seriesId = show.id
        item.seriesTitle = show.title
        item.parentId = show.id
        item.index = season.number
        item.childCount = season.episodes.count
        if let subject = index.match(season.key)?.subject { item.images = Self.picture(nil, subject) }
        item.imageFallbackItemId = show.id
        item.imageFallbackTags = self.item(show, index).images
        return item
    }

    private func item(_ episode: LibraryShelf.Episode, _ season: LibraryShelf.Season, of show: LibraryShelf.Show, _ index: LibraryIndex) -> MediaItem {
        var item = MediaItem(ref: ref(episode.id), kind: .episode, title: episode.title)
        item.seriesId = show.id
        item.seriesTitle = show.title
        item.workTitle = show.work ?? episode.file.recognisedTitle
        item.seasonId = "\(show.id)-\(season.number)"
        item.seasonTitle = season.number == 0 ? "特别篇" : "第 \(season.number) 季"
        item.parentId = item.seasonId
        item.parentIndex = season.number
        item.index = episode.number
        item.dateAdded = episode.file.date
        item.container = (episode.file.path as NSString).pathExtension.lowercased()
        item.imageFallbackItemId = show.id
        item.imageFallbackTags = self.item(show, index).images
        return item
    }

    private func item(_ film: LibraryShelf.Film, _ index: LibraryIndex) -> MediaItem {
        let match = index.match(film.key)
        var item = MediaItem(ref: ref(film.id), kind: .movie, title: match?.title ?? film.file.name.title)
        item.workTitle = match?.title ?? film.file.recognisedTitle
        item.year = film.file.name.year ?? match?.year
        item.images = Self.picture(film.image, match?.subject)
        item.dateAdded = film.file.date
        item.container = (film.file.path as NSString).pathExtension.lowercased()
        return item
    }

    private func episodes(_ show: LibraryShelf.Show, _ index: LibraryIndex, only: Int? = nil) -> [MediaItem] {
        show.seasons.filter { only == nil || $0.number == only }.flatMap { season in season.episodes.map { item($0, season, of: show, index) } }
    }

    /// With the favorites and the length from the last time any copy was played. `isMerged`: also with position and marks, for lists that
    /// are sorted by them. Elsewhere they would come back as if a server had reported them.
    private func known(_ items: [MediaItem], _ index: LibraryIndex, isMerged: Bool = false) -> [MediaItem] {
        zip(items, store.known(items)).map { item, known in
            var item = item
            item.runtime = known.length
            if isMerged { item.user = known.user }
            item.user.favorite = index.favorites.contains(item.ref.itemId)
            return item
        }
    }

    private func counted(_ item: MediaItem, _ episodes: [MediaItem], _ index: LibraryIndex) -> MediaItem {
        var item = item
        let states = store.known(episodes).map(\.user), left = states.filter { !$0.played }.count
        item.user.unplayedCount = left
        item.user.played = left == 0 && !states.isEmpty
        item.user.favorite = index.favorites.contains(item.ref.itemId)
        return item
    }

    private func find(_ id: String, _ index: LibraryIndex, _ shelf: LibraryShelf) -> (item: MediaItem, file: LibraryFile?)? {
        if let film = shelf.film(id) { return (known([item(film, index)], index)[0], film.file) }
        if let place = shelf.loose[id] {
            let show = shelf.shows[place.show], season = show.seasons[place.season]
            return season.episodes.first { $0.id == id }.map { (known([item($0, season, of: show, index)], index)[0], $0.file) }
        }
        let parts = id.split(separator: "-").map(String.init)
        guard let show = parts.first.flatMap(shelf.show) else { return nil }
        if parts.count == 1 { return (counted(item(show, index), episodes(show, index), index), nil) }
        guard let season = show.seasons.first(where: { String($0.number) == parts[1] }) else { return nil }
        if parts.count == 2 { return (counted(item(season, of: show, index), episodes(show, index, only: season.number), index), nil) }
        return season.episodes.first { $0.id == id }.map { (known([item($0, season, of: show, index)], index)[0], $0.file) }
    }

    // MARK: Browsing

    func libraries() async throws -> [Library] {
        let shelf = await book.read().shelf
        let shows = Library(serverId: account.id, itemId: "shows", name: "剧集", collectionType: "tvshows", imageTag: nil)
        let films = Library(serverId: account.id, itemId: "films", name: "电影", collectionType: "movies", imageTag: nil)
        return shelf.films.isEmpty ? [shows] : shelf.shows.isEmpty ? [films] : [shows, films]
    }

    func items(_ query: ItemQuery) async throws -> ItemPage {
        let (index, shelf) = await book.read()
        var kinds = Set(query.kinds)
        if kinds.isEmpty { kinds = query.parentId == "films" ? [.movie] : query.parentId == "shows" ? [.series] : [.series, .movie] }
        guard query.genres.isEmpty else { return ItemPage(items: [], total: 0) }
        let word = query.searchTerm.map(LibraryName.key) ?? ""

        /// What sorting needs, without making thousands of items.
        struct Row { let id: String, title: String, year: Int, added: Date }
        var rows: [Row] = []
        if kinds.contains(.series), query.parentId != "films" {
            for show in shelf.shows where word.isEmpty || show.words.contains(word) {
                rows.append(Row(id: show.id, title: show.title, year: show.year ?? 0, added: show.added))
            }
        }
        if !kinds.isDisjoint(with: [.movie, .video]), query.parentId != "shows" {
            for film in shelf.films where word.isEmpty || film.words.contains(word) {
                rows.append(Row(id: film.id, title: index.match(film.key)?.title ?? film.file.name.title,
                                year: film.file.name.year ?? index.match(film.key)?.year ?? 0, added: film.file.date))
            }
        }
        if !query.years.isEmpty { rows = rows.filter { query.years.contains($0.year) } }
        if query.favoritesOnly { rows = rows.filter { index.favorites.contains($0.id) } }
        if query.unplayedOnly {
            rows = rows.filter { row in
                let items = shelf.show(row.id).map { episodes($0, index) } ?? shelf.film(row.id).map { [item($0, index)] } ?? []
                return store.known(items).contains { !$0.user.played }
            }
        }
        rows.sort { a, b in
            switch query.sort {
            case .title:
                let order = a.title.localizedStandardCompare(b.title)
                return order == .orderedSame ? a.id < b.id : order == .orderedAscending
            case .premiereDate: return (a.year, a.id) < (b.year, b.id)
            case .random: return LibraryIndex.hash(a.id) < LibraryIndex.hash(b.id)
            default: return (a.added, a.id) < (b.added, b.id)
            }
        }
        if !query.ascending { rows.reverse() }
        let page = rows.dropFirst(query.start).prefix(max(0, query.limit)).compactMap { find($0.id, index, shelf)?.item }
        return ItemPage(items: page, total: rows.count)
    }

    func item(_ id: String) async throws -> MediaItem {
        let (index, shelf) = await book.read()
        guard let found = find(id, index, shelf) else { throw LibraryFailure.gone }
        return found.item
    }

    /// nil for shows and seasons.
    func file(_ id: String) async -> LibraryFile? {
        let (index, shelf) = await book.read()
        return find(id, index, shelf)?.file
    }

    func seasons(seriesId: String) async throws -> [MediaItem] {
        let (index, shelf) = await book.read()
        guard let show = shelf.show(seriesId) else { throw LibraryFailure.gone }
        return show.seasons.map { counted(item($0, of: show, index), episodes(show, index, only: $0.number), index) }
    }

    func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] {
        let (index, shelf) = await book.read()
        guard let show = shelf.show(seriesId) else { throw LibraryFailure.gone }
        let only = seasonId.flatMap { $0.split(separator: "-").last }.flatMap { Int($0) }
        return known(episodes(show, index, only: only), index)
    }

    func children(of id: String) async throws -> [MediaItem] {
        let parts = id.split(separator: "-").map(String.init)
        return parts.count > 1 ? try await episodes(seriesId: parts[0], seasonId: id) : try await seasons(seriesId: id)
    }

    func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        guard !LibraryName.key(term).isEmpty else { return [] }
        var query = ItemQuery(kinds: [.series, .movie], limit: limit)
        query.searchTerm = term
        return try await items(query).items
    }

    /// What was touched here, newest first: whole shows, and films.
    private func recent(_ index: LibraryIndex, _ shelf: LibraryShelf) -> (shows: [[MediaItem]], films: [MediaItem]) {
        var shows: Set<String> = [], films: Set<String> = []
        for id in store.touched(server: account.id) {
            if shelf.film(id) != nil { films.insert(id) } else if let place = shelf.loose[id] { shows.insert(shelf.shows[place.show].id) }
            else if shelf.show(id) != nil { shows.insert(id) }
        }
        return (shows.compactMap(shelf.show).map { known(episodes($0, index), index, isMerged: true) },
                known(films.compactMap(shelf.film).map { item($0, index) }, index, isMerged: true))
    }

    private static func isStarted(_ item: MediaItem) -> Bool { !item.user.played && item.user.position > 0 && (item.progress ?? 0) < 0.95 }
    private static func isNewer(_ a: MediaItem, _ b: MediaItem) -> Bool { (a.user.lastPlayed ?? .distantPast) > (b.user.lastPlayed ?? .distantPast) }

    /// The episode after the one played last, unless that one, or it, is under way. Specials don't count: they come
    /// between episodes, and nobody says where.
    private static func next(in all: [MediaItem]) -> MediaItem? {
        let episodes = all.filter { $0.parentIndex != 0 }
        guard let last = episodes.indices.filter({ episodes[$0].user.lastPlayed != nil || episodes[$0].user.played })
            .max(by: { (episodes[$0].user.lastPlayed ?? .distantPast, $0) < (episodes[$1].user.lastPlayed ?? .distantPast, $1) }),
            episodes[last].user.played, var next = episodes[(last + 1)...].first(where: { !$0.user.played }), !isStarted(next) else { return nil }
        next.user.lastPlayed = episodes[last].user.lastPlayed
        return next
    }

    func homeSections() async throws -> [HomeSection] {
        let (index, shelf) = await book.read()
        let recent = recent(index, shelf)
        let started = (recent.shows.compactMap { $0.filter(Self.isStarted).min(by: Self.isNewer) } + recent.films.filter(Self.isStarted)).sorted(by: Self.isNewer)
        let next = recent.shows.compactMap(Self.next).sorted(by: Self.isNewer)
        let shows = shelf.shows.sorted { $0.added > $1.added }.prefix(20).map { counted(item($0, index), episodes($0, index), index) }
        let films = known(shelf.films.sorted { $0.file.date > $1.file.date }.prefix(20).map { item($0, index) }, index)
        return [
            HomeSection(id: "\(account.id)/resume", kind: .continueWatching, title: "继续观看", items: Array(started.prefix(20))),
            HomeSection(id: "\(account.id)/next", kind: .nextUp, title: "下一集", items: Array(next.prefix(20))),
            HomeSection(id: "\(account.id)/shows", kind: .latest, title: "最近添加的剧集", items: shows, libraryId: "shows"),
            HomeSection(id: "\(account.id)/films", kind: .latest, title: "最近添加的电影", items: films, libraryId: "films"),
        ].filter { !$0.items.isEmpty }
    }

    func nextUp(seriesId: String?) async throws -> [MediaItem] {
        let (index, shelf) = await book.read()
        guard let seriesId else { return recent(index, shelf).shows.compactMap(Self.next).sorted(by: Self.isNewer) }
        guard let show = shelf.show(seriesId) else { return [] }
        let list = known(episodes(show, index), index, isMerged: true)
        return (list.filter(Self.isStarted).min(by: Self.isNewer) ?? Self.next(in: list)).map { [$0] } ?? []
    }

    func similar(to id: String) async throws -> [MediaItem] { [] }
    func genres(parentId: String?) async throws -> [String] { [] }

    func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? {
        guard kind == .primary, let tag else { return nil }
        if tag.hasPrefix("img-") { return home.appendingPathComponent("images/" + tag.dropFirst(4)) }
        return tag.hasPrefix("bgm") ? Int(tag.dropFirst(3)).flatMap(LocalShows.cover) : nil
    }
    func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }

    // MARK: Playback

    func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource {
        let (index, shelf) = await book.read()
        guard let (item, file) = find(item.ref.itemId, index, shelf), let file else { throw LibraryFailure.gone }
        let address = try await files.address(file.path)
        var source = PlaybackSource(item: item, url: address.url)
        source.headers = address.headers
        source.login = address.login
        source.startPosition = startPosition ?? 0
        source.duration = item.runtime
        source.streams = await subtitles(of: file)
        return source
    }

    /// Fetched here: the player would need a password for each of them, and could not say when one is missing.
    private func subtitles(of file: LibraryFile) async -> [MediaStream] {
        let stem = ((file.path as NSString).lastPathComponent as NSString).deletingPathExtension
        return await withTaskGroup(of: (Int, MediaStream)?.self) { group in
            for (number, path) in file.subtitles.prefix(16).enumerated() {
                group.addTask { [files, home] in
                    guard var url = try? await files.address(path).url else { return nil }
                    if !url.isFileURL {
                        guard let data = try? await files.data(path), data.count < 20 << 20 else { return nil }
                        let folder = home.appendingPathComponent("subtitles")
                        url = folder.appendingPathComponent(LibraryIndex.hash(path) + "." + (path as NSString).pathExtension.lowercased())
                        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        guard (try? data.write(to: url, options: .atomic)) != nil else { return nil }
                    }
                    let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                    let mark = name.dropFirst(stem.count).trimmingCharacters(in: CharacterSet(charactersIn: " .-_[]()"))
                    var stream = MediaStream(index: 1000 + number, kind: .subtitle)
                    stream.isExternal = true
                    stream.deliveryURL = url
                    stream.codec = (path as NSString).pathExtension.lowercased()
                    stream.language = Self.language(mark)
                    stream.title = mark.isEmpty ? name : mark
                    return (number, stream)
                }
            }
            var found: [(Int, MediaStream)] = []
            for await stream in group { if let stream { found.append(stream) } }
            return found.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func language(_ mark: String) -> String? {
        let words = Set(mark.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        if !words.isDisjoint(with: ["sc", "tc", "chs", "cht", "zh", "chi", "zho", "gb", "big5", "hans", "hant"]) || mark.contains(/[简繁中]/) { return "chi" }
        if !words.isDisjoint(with: ["jp", "ja", "jpn", "jap"]) || mark.contains("日") { return "jpn" }
        if !words.isDisjoint(with: ["en", "eng"]) || mark.contains("英") { return "eng" }
        return nil
    }

    func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
    func setPlayed(_ itemId: String, _ played: Bool) async throws {}
    func setFavorite(_ itemId: String, _ favorite: Bool) async throws {
        try await book.setFavorite(itemId, favorite)
    }
}

// MARK: - Scanning

extension LibraryClient {
    private static let videos: Set<String> = ["mkv", "mp4", "m4v", "avi", "wmv", "mov", "ts", "m2ts", "webm", "flv", "rmvb", "mpg", "mpeg", "ogm"]
    private static let texts: Set<String> = ["srt", "ass", "ssa", "vtt", "sup"]
    private static let pictures: Set<String> = ["jpg", "jpeg", "png", "webp"]

    /// Goes through all folders. A folder that can't be read just now keeps what was known of it; a source that is away
    /// changes nothing, and one without any files left counts as away too. Only `byHand` that is believed: a disk that
    /// isn't mounted leaves an empty folder as well. true: something is different.
    func scan(byHand: Bool = false, _ found: @escaping @Sendable (Int) -> Void = { _ in }) async throws -> Bool {
        /// Not a tuple: the optimizer of Swift 6.4 loses the number in `(Int, Result<[LibraryEntry], any Error>)` from a task group.
        struct Answer: Sendable { let number: Int; let entries: Result<[LibraryEntry], any Error> }
        let before = await book.read().index, old = before.folders, isCurrent = before.version == LibraryIndex.version
        var folders: [String: LibraryIndex.Folder] = [:], line = [(path: "", depth: 0)], count = 0
        var root: [LibraryEntry] = [], isPartial = false
        while !line.isEmpty {
            try Task.checkCancellation()
            let batch = Array(line.prefix(4))
            line.removeFirst(batch.count)
            let answers = await withTaskGroup(of: Answer.self) { group in
                for (number, folder) in batch.enumerated() {
                    group.addTask { [files] in
                        let entries: Result<[LibraryEntry], any Error>
                        do { entries = .success(try await files.list(folder.path)) } catch { entries = .failure(error) }
                        return Answer(number: number, entries: entries)
                    }
                }
                var listed = [Result<[LibraryEntry], any Error>?](repeating: nil, count: batch.count)
                for await answer in group where listed.indices.contains(answer.number) { listed[answer.number] = answer.entries }
                return listed
            }
            for (number, folder) in batch.enumerated() {
                do {
                    guard let answer = answers[number] else { throw LibraryFailure.answer(0) }
                    let listed = try answer.get(), entries = try await withDisc(listed)
                    if folder.path.isEmpty { root = listed }
                    // The place of a drive that isn't there. Deeper down people do empty folders.
                    if folder.depth == 1, listed.isEmpty, !byHand { throw LibraryFailure.answer(0) }
                    let (own, inner) = Self.read(folder.path, entries, old[folder.path], before.kept.gone[folder.path] ?? [], isCurrent: isCurrent)
                    if !own.files.isEmpty || !own.images.isEmpty { folders[folder.path] = own }
                    count += own.files.count
                    if folder.depth < 12 { line += inner.map { ($0, folder.depth + 1) } }
                } catch let error as LibraryFailure where !folder.path.isEmpty {
                    guard try await isThere(folder.path, error) else { continue }
                    // A NAS often has one that never opens. What was known in it isn't lost.
                    let known = old.filter { $0.key == folder.path || $0.key.hasPrefix(folder.path + "/") }
                    isPartial = isPartial || !known.isEmpty
                    folders.merge(known) { new, _ in new }
                }
            }
            found(count)
        }
        try Task.checkCancellation()
        if old.values.contains(where: { !$0.files.isEmpty }), !folders.values.contains(where: { !$0.files.isEmpty }) {
            guard byHand, try await Set(files.list("").map(\.path)) == Set(root.map(\.path)) else { throw LibraryFailure.offline }
        }
        let new = folders, changed = new != old || !isCurrent, isWhole = !isPartial
        let (index, shelf) = await book.change { index in
            index.take(new)
            index.isPartial = !isWhole
        }
        try await fetchPictures(index, shelf)
        let own = downloaded(index, shelf)
        guard !own.isEmpty else {
            await link()
            return changed
        }
        await book.change { $0.matches.merge(own) { _, new in new } }
        await link()
        return true
    }

    /// The folder may be the one 自动追番 downloads to. What was played from there has its subject already.
    private func downloaded(_ index: LibraryIndex, _ shelf: LibraryShelf) -> [String: LibraryMatch] {
        guard account.kind == .folder, let base = LocalShows.real(account.url) else { return [:] }
        var found: [String: LibraryMatch] = [:]
        for season in shelf.shows.lazy.flatMap(\.seasons) where season.number > 0 && index.match(season.key)?.subject == nil && index.choices[season.key] == nil {
            let files = season.episodes.compactMap { episode in episode.number.map { (base + "/" + episode.file.path, $0) } }
            guard let known = downloads.knownSubject(of: Dictionary(files) { first, _ in first }) else { continue }
            found[season.key] = LibraryMatch(subject: known.id, title: known.title, year: known.year, numbers: season.episodes.compactMap(\.number))
        }
        return found
    }

    /// A folder that can't be read: whether it is there all the same. Throws when it is the whole source that is away.
    private func isThere(_ path: String, _ failure: LibraryFailure) async throws -> Bool {
        try Task.checkCancellation()
        switch failure {
        case .gone:
            guard let around = try? await files.list((path as NSString).deletingLastPathComponent) else { return true }
            return around.contains { $0.path == path }
        case .offline:
            _ = try await files.list("")
            return true
        default: return true
        }
    }

    /// A disc is its longest title, under the name of the folder. Some keep all their discs in a folder of that name.
    private func withDisc(_ entries: [LibraryEntry]) async throws -> [LibraryEntry] {
        guard let disc = entries.first(where: { $0.isFolder && $0.name.uppercased() == "BDMV" }) else { return entries }
        var titles: [LibraryEntry] = []
        do { titles = try await files.list(disc.path + "/STREAM") } catch let failure as LibraryFailure where failure != .offline {}
        guard let longest = titles.filter({ !$0.isFolder && $0.name.lowercased().hasSuffix(".m2ts") }).max(by: { $0.size < $1.size }) else { return entries }
        return entries.filter { $0 != disc } + [longest]
    }

    private static func read(_ path: String, _ entries: [LibraryEntry], _ old: LibraryIndex.Folder?,
                             _ gone: Set<String>, isCurrent: Bool) -> (LibraryIndex.Folder, inner: [String]) {
        func kind(_ entry: LibraryEntry) -> String { (entry.name as NSString).pathExtension.lowercased() }
        func stem(_ entry: LibraryEntry) -> String { (entry.name as NSString).deletingPathExtension }
        // Downloaders keep a note next to what isn't finished.
        let unfinished = Set(entries.filter { ["aria2", "part", "!qb", "xltd", "td"].contains(kind($0)) }.map(stem))
        let videos = entries.filter {
            !$0.isFolder && $0.size > 0 && Self.videos.contains(kind($0)) && !unfinished.contains($0.name) && !LibraryName.isExtra($0.path)
        }
        let texts = entries.filter { !$0.isFolder && Self.texts.contains(kind($0)) }
        // Names depend on each other, also on those that were here before.
        let past = Dictionary((old?.files ?? []).map { ($0.path, $0.name) }) { first, _ in first }, here = Set(videos.map(\.path))
        let isSame = isCurrent && Set(past.keys) == here
        var folder = LibraryIndex.Folder()
        let beside = LibraryName.Neighbours(isSame ? [] : Array(gone.union(LibraryIndex.teachers(old?.files ?? [], without: Array(here))).union(videos.map(\.name))))
        folder.files = videos.map { entry in
            let isDisc = ("/" + entry.path).uppercased().hasSuffix("/BDMV/STREAM/" + entry.name.uppercased())
            let title = (path as NSString).lastPathComponent
            var name = isSame ? past[entry.path]! : isDisc && !path.isEmpty ? LibraryName.read(path + "/" + title + ".m2ts") : LibraryName.read(entry.path, beside: beside)
            // Once an episode, always one: its progress is kept under that.
            if isCurrent, !name.isEpisode, let old = past[entry.path], old.isEpisode { name = old }
            let own = stem(entry)
            let subtitles = texts.filter { text in
                let name = stem(text)
                return name == own || (name.hasPrefix(own) && !name.dropFirst(own.count).first!.isLetter && !name.dropFirst(own.count).first!.isNumber)
            }
            return LibraryFile(path: entry.path, size: entry.size, date: entry.date, name: name, subtitles: subtitles.map(\.path).sorted())
        }.sorted { $0.path < $1.path }
        let stems = Set(videos.map(stem))
        for entry in entries where !entry.isFolder && pictures.contains(kind(entry)) && entry.size < 8 << 20 {
            if LibraryShelf.isPoster(entry.name) || stems.contains(stem(entry)) { folder.images[entry.name] = entry.date }
        }
        let inner = entries.filter { $0.isFolder && !LibraryName.isExtraFolder($0.name) && !["VIDEO_TS", "CERTIFICATE"].contains($0.name.uppercased()) }
        return (folder, inner.map(\.path).sorted())
    }

    /// Copies the posters that are shown, so they are there without the source and need no password.
    private func fetchPictures(_ index: LibraryIndex, _ shelf: LibraryShelf) async throws {
        try Task.checkCancellation()
        let wanted = Set(shelf.shows.compactMap(\.image) + shelf.films.compactMap(\.image))
        let place = home.appendingPathComponent("images", isDirectory: true)
        let have = Set((try? FileManager.default.contentsOfDirectory(atPath: place.path)) ?? [])
        for old in have.subtracting(wanted) { try? FileManager.default.removeItem(at: place.appendingPathComponent(old)) }
        guard !wanted.isSubset(of: have) else { return }
        try? FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
        for (folder, content) in index.folders {
            for (image, date) in content.images {
                let name = LibraryShelf.imageName(folder, image, date)
                guard wanted.contains(name), !have.contains(name) else { continue }
                try Task.checkCancellation()
                if let data = try? await files.data(folder.isEmpty ? image : folder + "/" + image) {
                    try? data.write(to: place.appendingPathComponent(name), options: .atomic)
                }
            }
        }
    }

    // MARK: Matching

    private func place(_ show: LibraryShelf.Show, _ season: LibraryShelf.Season) -> WorkPlace {
        WorkPlace(server: account.id, series: show.id, season: season.number)
    }

    private func place(_ film: LibraryShelf.Film) -> WorkPlace { WorkPlace(server: account.id, series: film.id, season: nil) }

    /// Tells the store what each season and film is, so that it is one work with every other copy, and that it is nothing
    /// where there is no answer any more. Costs nothing when that is known. `key`: only this one, just decided.
    /// A scan or a search takes minutes, and the user may decide meanwhile: only the index of this moment counts.
    private func link(only key: String? = nil) async {
        await book.withCurrent { index, shelf in store.settle(settled(index, shelf, only: key)) }
    }

    private func settled(_ index: LibraryIndex, _ shelf: LibraryShelf, only key: String?) -> [SettledPlace] {
        var places: [SettledPlace] = []
        func add(_ own: String, _ place: WorkPlace, _ title: String, _ numbers: [Int], _ query: @autoclosure () -> LibraryQuery?) {
            guard key == nil || key == own else { return }
            let match = index.match(own)
            // Not asked yet, or again since names are read differently: until there is an answer the last one counts.
            guard match != nil || key != nil || query() == nil else { return }
            places.append(SettledPlace(place: place, title: title, links: match.map { Self.links($0, numbers) } ?? []))
        }
        for show in shelf.shows {
            for season in show.seasons where season.number > 0 {
                add(season.key, place(show, season), show.title, season.episodes.compactMap(\.number), shelf.query(show, season))
            }
        }
        for film in shelf.films { add(film.key, place(film), film.file.name.title, [], shelf.query(film)) }
        return places
    }

    private static func links(_ match: LibraryMatch, _ numbers: [Int]) -> [SettledPlace.Link] {
        guard let subject = match.subject else { return [] }
        let parts = match.parts.filter { $0.first <= $0.last }
        // The subject begins at a later number: what comes before that, or after its end, is something else.
        let isAll = !parts.contains { $0.subject == subject } || numbers.allSatisfy { number in parts.contains { ($0.first...$0.last).contains(number) } }
        return (isAll ? [.init(subject: subject, title: match.title)] : [])
            + parts.map { .init(subject: $0.subject, title: $0.subject == subject ? match.title : nil, episodes: $0.first...$0.last, offset: $0.offset) }
    }

    private typealias Open = (key: String, query: LibraryQuery, added: Date)

    /// What isn't known yet: what is probably anime first, then the newest.
    private func due() async -> [Open] {
        let (index, shelf) = await book.read()
        var open: [Open] = []
        func isDue(_ key: String, _ query: LibraryQuery) -> Bool {
            guard index.choices[key] == nil else { return false }
            guard let match = index.matches[key] else { return true }
            if match.subject != nil { return match.reach.map { query.numbers.max() ?? 0 > $0 && match.numbers != query.numbers } ?? false }
            // A name without an answer isn't asked again for every new episode.
            let isNew = match.reason != .nothing && match.numbers != query.numbers
            return isNew || match.date.timeIntervalSinceNow < (query.isAnime ? -14 : -90) * 86400
        }
        for show in shelf.shows {
            for season in show.seasons { if let query = shelf.query(show, season), isDue(season.key, query) { open.append((season.key, query, show.added)) } }
        }
        for film in shelf.films { if let query = shelf.query(film), isDue(film.key, query) { open.append((film.key, query, film.file.date)) } }
        return open.sorted { $0.query.isAnime == $1.query.isAnime ? $0.added > $1.added : $0.query.isAnime }
    }

    func hasNew() async -> Bool { await !due().isEmpty }

    /// Looks some of it up. true: something was found.
    func matchNew(limit: Int = 200, _ progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> Bool {
        let all = await due(), due = all.prefix(limit)
        guard !due.isEmpty else { return false }
        var fresh: [String: LibraryMatch] = [:], isFound = false
        func keep() async {
            let new = fresh
            fresh = [:]
            await book.change { index in
                for (key, match) in new {
                    if match.subject != nil || index.matches[key]?.subject == nil { index.matches[key] = match } else {
                        // What was certain stays, and isn't asked again until there are other numbers.
                        index.matches[key]?.numbers = match.numbers
                    }
                }
            }
            await link()
        }
        for (number, group) in due.enumerated() {
            progress(number, all.count)
            do { fresh[group.key] = try await matcher.match(group.query) } catch {
                await keep()
                throw error
            }
            isFound = isFound || fresh[group.key]?.subject != nil
            if fresh.count >= 20 { await keep() }
        }
        await keep()
        return isFound
    }

    func search(works words: String) async throws -> [LibrarySubject] { try await matcher.lookup.search(words) }

    /// Of a season, or of all files of one film.
    private struct Target { var places: [WorkPlace], query: LibraryQuery }

    private func target(_ key: String, _ shelf: LibraryShelf) -> Target? {
        let films = shelf.films.filter { $0.key == key }
        if let film = films.first { return Target(places: films.map(place), query: shelf.query(film, always: true)!) }
        for show in shelf.shows {
            guard let season = show.seasons.first(where: { $0.key == key }) else { continue }
            return Target(places: [place(show, season)], query: LibraryQuery(titles: [show.title], season: season.number, part: show.part, numbers: season.numbers,
                                                                                     countsInSeason: season.episodes.allSatisfy(\.file.name.countsInSeason)))
        }
        return nil
    }

    /// The user's latest word, also over a correction made on a page before.
    private func decide(_ key: String, _ places: [WorkPlace], _ choice: LibraryIndex.Choice?) async {
        await book.change { $0.choices[key] = choice }
        for place in places { while store.undoCorrection(place) {} }
        await link(only: key)
    }

    func assign(_ key: String, _ subject: LibrarySubject, start: Int?) async throws {
        guard let target = target(key, await book.read().shelf) else { throw LibraryFailure.gone }
        var match: LibraryMatch
        if let start {
            match = LibraryMatch(subject: subject.id, title: subject.title, year: subject.year, numbers: target.query.numbers)
            if start > 1 {
                let last = subject.eps > 0 ? start + subject.eps - 1 : max(start, target.query.numbers.max() ?? start)
                match.parts = [.init(subject: subject.id, first: start, last: last, offset: start - 1)]
            }
        } else {
            match = try await matcher.match(target.query, chosen: subject)
        }
        await decide(key, target.places, .init(match: match))
    }

    func keep(_ key: String) async {
        guard let target = target(key, await book.read().shelf) else { return }
        await decide(key, target.places, .init(match: LibraryMatch()))
    }

    func undo(_ key: String) async {
        let (index, shelf) = await book.read()
        guard index.choices[key] != nil else { return }
        await decide(key, target(key, shelf)?.places ?? [], nil)
    }

    // MARK: Groups

    private func status(_ key: String, _ season: LibraryShelf.Season?, _ index: LibraryIndex) -> LibraryGroup.Status {
        if let choice = index.choices[key]?.match { return choice.subject.map { .assigned(subject: $0, title: choice.title ?? "") } ?? .kept }
        if let match = index.matches[key], let subject = match.subject { return .matched(subject: subject, title: match.title ?? "") }
        if let season, season.episodes.allSatisfy({ $0.number == nil }), let doubt = season.episodes.lazy.compactMap(\.file.name.doubt).first {
            return .unmatched(doubt == .contradiction ? .contradiction : .unreadable)
        }
        if let season, season.episodes.allSatisfy({ $0.number == nil }) { return .unmatched(.range) }
        return .unmatched(index.matches[key]?.reason ?? .waiting)
    }

    /// Whether the user should look at it. Most of a library may be films and series that are no anime: they are shown by
    /// their file names and need no decision.
    private static func isOpen(_ status: LibraryGroup.Status, _ match: LibraryMatch?, isAnime: Bool) -> Bool {
        guard case .unmatched(let reason) = status, reason != .waiting else { return false }
        return isAnime || match?.reason == .several || match?.reason == .mismatch
    }

    func openCount() async -> Int { await groups(isOpen: true, words: "").count }

    /// Specials belong to their show and aren't listed.
    func groups(isOpen: Bool, words: String) async -> [LibraryGroup] {
        let (index, shelf) = await book.read(), word = LibraryName.key(words)
        func folder(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
        var found: [LibraryGroup] = []
        for show in shelf.shows {
            for season in show.seasons where season.number > 0 {
                let status = status(season.key, season, index), place = folder(season.episodes[0].file.path)
                guard !isOpen || Self.isOpen(status, index.matches[season.key], isAnime: show.isAnime), word.isEmpty || show.words.contains(word) || LibraryName.key(place).contains(word) else { continue }
                found.append(LibraryGroup(id: season.key, title: show.title, season: season.number, year: show.year, episodes: season.numbers,
                                          files: season.episodes.count, folder: place, status: status, candidates: index.matches[season.key]?.candidates ?? []))
            }
        }
        var seen: Set<String> = []
        for film in shelf.films where seen.insert(film.key).inserted {
            let status = status(film.key, nil, index), place = folder(film.file.path)
            guard !isOpen || Self.isOpen(status, index.matches[film.key], isAnime: shelf.query(film) != nil), word.isEmpty || film.words.contains(word) || LibraryName.key(place).contains(word) else { continue }
            found.append(LibraryGroup(id: film.key, title: film.file.name.title, year: film.file.name.year, episodes: [], files: 1, folder: place, status: status,
                                      candidates: index.matches[film.key]?.candidates ?? []))
        }
        return found.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? ($0.season ?? 0, $0.id) < ($1.season ?? 0, $1.id) : order == .orderedAscending
        }
    }

    func paths(_ key: String) async -> [String] {
        let shelf = await book.read().shelf
        return shelf.films.filter { $0.key == key }.map(\.file.path)
            + shelf.shows.flatMap(\.seasons).filter { $0.key == key }.flatMap { $0.episodes.map(\.file.path) }
    }
}
