import Foundation

/// Episodes that Aroha has downloaded itself, as a source without a server. `ServerManager.client` knows it, but it is
/// never one of the accounts, so no list, search or backup shows it.
///
/// Each Bangumi subject is a series of its own, linked to its subject, and an episode's number is the `ep` of that
/// subject. Ids are "bgm568244", "bgm568244-3" (season) and "bgm568244-3-5" (episode): they never contain a path, and no
/// server's own ids look like them.
public final class LocalShows: MediaServerClient, @unchecked Sendable {
    public static let serverId = "aroha-downloads"
    public static let shared = LocalShows(memory: ArohaPaths.appSupport.appendingPathComponent("local_shows.json"), store: .shared)

    public struct File: Hashable, Sendable {
        /// Relative to `root`.
        public let path: String
        public let size: Int64
        public let date: Date
    }

    public enum Failure: LocalizedError {
        case noFolder, notAllowed, gone, wrongEpisode, noFavorites

        public var errorDescription: String? {
            switch self {
            case .noFolder: "找不到下载文件夹"
            case .notAllowed: "只能播放下载文件夹里的视频"
            case .gone: "这一集已经不在下载文件夹里了"
            case .wrongEpisode: "这个文件和集号对不上"
            case .noFavorites: "下载的番剧不能收藏"
            }
        }
    }

    /// `kind` means nothing here; there is no server to talk to.
    public let account = ServerAccount(id: serverId, kind: .emby, name: "已下载", url: "", userId: "", userName: nil, tokenRef: nil)

    private struct Season: Codable {
        /// Of the file played last, relative to `root`.
        var folder: String
        /// The file played for an episode, by number.
        var picks: [Int: String] = [:]
    }
    private struct Show: Codable {
        var title: String
        var year: Int?
        var seasons: [Int: Season] = [:]
    }

    private let memory: URL
    private let store: WorkStore
    private let lock = NSLock() // guards the two below
    private var shows: [Int: Show]
    private var folder: URL?

    /// `memory`: which show is where, so that an id still leads to its file after a relaunch.
    init(memory: URL, store: WorkStore) {
        self.memory = memory
        self.store = store
        shows = (try? Data(contentsOf: memory)).flatMap { try? JSONDecoder().decode([Int: Show].self, from: $0) } ?? [:]
    }

    /// The folder the shows are in. nil: there is none.
    public var root: URL? {
        get { lock.withLock { folder } }
        set { lock.withLock { folder = newValue } }
    }

    // MARK: Ids

    private struct Key {
        let subject: Int
        var season: Int?
        var number: Int?

        init(_ subject: Int, _ season: Int? = nil, _ number: Int? = nil) {
            self.subject = subject; self.season = season; self.number = number
        }

        init?(_ id: String) {
            guard id.hasPrefix("bgm") else { return nil }
            let parts = id.dropFirst(3).split(separator: "-", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
            guard (1...3).contains(parts.count), parts.allSatisfy({ $0 > 0 }) else { return nil }
            self.init(parts[0], parts.count > 1 ? parts[1] : nil, parts.count > 2 ? parts[2] : nil)
        }

        var text: String {
            let numbers: [Int?] = [subject, season, number]
            return "bgm" + numbers.compactMap { $0.map(String.init) }.joined(separator: "-")
        }
        var ref: ItemRef { ItemRef(serverId: LocalShows.serverId, itemId: text) }
    }

    // MARK: Files

    private static let formats: Set<String> = ["mkv", "mp4", "m4v", "avi", "wmv", "mov", "ts", "m2ts", "webm", "flv", "rmvb"]

    /// Unfinished files end in ".part", so the extension alone leaves them out.
    private static func isVideo(_ name: String) -> Bool {
        !name.hasPrefix(".") && formats.contains((name as NSString).pathExtension.lowercased())
    }

    private static func real(_ path: String) -> String? {
        guard let found = realpath(path, nil) else { return nil }
        defer { free(found) }
        return String(cString: found)
    }

    /// The downloaded videos, newest first. Empty while the folder isn't there. Reads the disk: keep it off the main thread.
    public func files() throws -> [File] {
        guard let root, let base = Self.real(root.path) else { return [] }
        guard let list = FileManager.default.enumerator(atPath: base) else { throw Failure.noFolder }
        var found: [File] = []
        for case let path as String in list {
            let info = list.fileAttributes
            // Links are never followed. The layout is show / season / file; the folder may be someone's whole disk.
            if info?[.type] as? FileAttributeType == .typeDirectory {
                // Unfinished downloads are in a folder with a dot, complete files among them.
                if list.level >= 5 || (path as NSString).lastPathComponent.hasPrefix(".") { list.skipDescendants() }
                continue
            }
            guard info?[.type] as? FileAttributeType == .typeRegular, Self.isVideo((path as NSString).lastPathComponent),
                  let size = (info?[.size] as? NSNumber)?.int64Value, size > 0 else { continue }
            found.append(File(path: path, size: size, date: info?[.modificationDate] as? Date ?? .distantPast))
        }
        return found.sorted { ($1.date, $0.path) < ($0.date, $1.path) }
    }

    /// Refuses everything but a finished video that really is below the folder. Asked again whenever one is played.
    private func locate(_ path: String) throws -> (file: File, url: URL) {
        guard let root, let base = Self.real(root.path) else { throw Failure.noFolder }
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.utf8.contains(0), path.utf8.count < 1024, parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }),
              let name = parts.last, Self.isVideo(String(name)) else { throw Failure.notAllowed }
        let full = (base == "/" ? "" : base) + "/" + path
        guard let real = Self.real(full) else { throw Failure.gone }
        // Different: something on the way is a link.
        guard real == full else { throw Failure.notAllowed }
        let info = try? FileManager.default.attributesOfItem(atPath: real)
        guard info?[.type] as? FileAttributeType == .typeRegular, let size = (info?[.size] as? NSNumber)?.int64Value, size > 0
        else { throw Failure.notAllowed }
        return (File(path: path, size: size, date: info?[.modificationDate] as? Date ?? .distantPast), URL(fileURLWithPath: real))
    }

    /// What "[Group] Show S02E05.mkv" says about itself; the last such mark counts. `number` nil: an episode 5.5.
    static func label(_ name: String) -> (season: Int, number: Int?)? {
        guard let mark = name.matches(of: /(?i)S(\d{1,3})E(\d{1,4})(\.5)?(?!\d)/).last, let season = Int(mark.1),
              let number = Int(mark.2) else { return nil }
        return (season, mark.3 == nil ? number : nil)
    }

    /// The files of one season by number. Of two for one episode the one that was played counts, else the newest.
    private func files(of season: Int, _ known: Season) -> [Int: File] {
        guard let root else { return [:] }
        var found: [Int: File] = [:]
        let folder = root.appendingPathComponent(known.folder).path
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] {
            guard let label = Self.label(name), label.season == season, let number = label.number, number > 0,
                  let file = try? locate(known.folder.isEmpty ? name : known.folder + "/" + name).file,
                  found[number].map({ $0.date < file.date }) ?? true else { continue }
            found[number] = file
        }
        for (number, path) in known.picks { if let file = try? locate(path).file { found[number] = file } }
        return found
    }

    // MARK: Shows

    /// The item to play for a downloaded file. `number` is the `ep` of the Bangumi subject.
    public func episode(path: String, subject: Int, title: String, season: Int, number: Int) throws -> MediaItem {
        let file = try locate(path).file
        let (name, year) = Self.name(title)
        guard subject > 0, season > 0, number > 0, !name.isEmpty else { throw Failure.wrongEpisode }
        // A wrong number would mark a wrong episode on Bangumi.
        if let label = Self.label((path as NSString).lastPathComponent), label != (season, number) { throw Failure.wrongEpisode }
        let show = lock.withLock {
            var show = shows[subject] ?? Show(title: name)
            show.title = name
            show.year = year ?? show.year
            let folder = (path as NSString).deletingLastPathComponent
            show.seasons[season, default: Season(folder: folder)].folder = folder
            show.seasons[season]?.picks[number] = path
            shows[subject] = show
            do { try JSONEncoder().encode(shows).write(to: memory, options: .atomic) } catch {
                Log.warn("local", "the downloaded shows could not be saved: \(error.localizedDescription)")
            }
            return show
        }
        link(subject, season, show)
        return item(Key(subject, season, number), show, file)
    }

    /// "药屋少女的呢喃 (2023)" → the name alone, as every search wants it, and the year.
    static func name(_ title: String) -> (name: String, year: Int?) {
        let title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300))
        guard let mark = title.firstMatch(of: /\s*[(（]((?:19|20)\d\d)[)）]$/), mark.range.lowerBound > title.startIndex else { return (title, nil) }
        return (String(title[..<mark.range.lowerBound]), Int(mark.1))
    }

    /// Ties the season to its subject, so that it is one work with every other copy. Costs nothing once it is there.
    private func link(_ subject: Int, _ season: Int, _ show: Show) {
        let isNamed = store.work(subject: subject).map { !$0.title.isEmpty } ?? false
        // Without a title the store adds the season to the name itself.
        let saysSeason = show.title.contains(/第.{1,3}[季期部]|(?i)season|[ⅡⅢⅣⅤⅥ]/)
        store.link(WorkPlace(server: Self.serverId, series: Key(subject).text, season: season), subject: subject, origin: .server,
                   title: !isNamed && saysSeason ? show.title : nil, seriesTitle: show.title)
    }

    private func show(_ subject: Int) throws -> Show {
        guard let show = lock.withLock({ shows[subject] }) else { throw Failure.gone }
        return show
    }

    // MARK: Items

    private func item(_ key: Key, _ show: Show, _ file: File? = nil) -> MediaItem {
        let series = Key(key.subject)
        guard let season = key.season else {
            var item = MediaItem(ref: key.ref, kind: .series, title: show.title)
            item.childCount = show.seasons.count
            item.images = [.primary: "cover"]
            item.year = show.year
            return item
        }
        var item = MediaItem(ref: key.ref, kind: .season, title: "第 \(season) 季")
        item.seriesId = series.text
        item.seriesTitle = show.title
        item.imageFallbackItemId = series.text
        item.imageFallbackTags = [.primary: "cover"]
        guard let number = key.number else {
            item.parentId = series.text
            item.index = season
            item.providerIds = ["bangumi": String(key.subject)]
            return item
        }
        item.kind = .episode
        item.title = "第 \(number) 集"
        item.seasonId = Key(key.subject, season).text
        item.seasonTitle = "第 \(season) 季"
        item.parentId = item.seasonId
        item.parentIndex = season
        item.index = number
        item.dateAdded = file?.date
        item.container = file.map { ($0.path as NSString).pathExtension.lowercased() }
        // Known from the last time any copy of it was played.
        item.runtime = store.duration(of: item)
        return item
    }

    public func item(_ id: String) async throws -> MediaItem {
        guard let key = Key(id) else { throw Failure.gone }
        let show = try show(key.subject)
        guard let season = key.season else { return item(key, show) }
        guard let known = show.seasons[season] else { throw Failure.gone }
        guard let number = key.number else { return item(key, show) }
        guard let file = files(of: season, known)[number] else { throw Failure.gone }
        return item(key, show, file)
    }

    public func children(of id: String) async throws -> [MediaItem] {
        guard let key = Key(id) else { throw Failure.gone }
        return key.season == nil ? try await seasons(seriesId: id) : try await episodes(seriesId: Key(key.subject).text, seasonId: id)
    }

    public func seasons(seriesId: String) async throws -> [MediaItem] {
        guard let key = Key(seriesId) else { throw Failure.gone }
        let show = try show(key.subject)
        return show.seasons.keys.sorted().map { item(Key(key.subject, $0), show) }
    }

    public func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] {
        guard let key = Key(seriesId) else { throw Failure.gone }
        let show = try show(key.subject), only = seasonId.flatMap { Key($0)?.season }
        return show.seasons.filter { only == nil || $0.key == only }.sorted { $0.key < $1.key }.flatMap { season, known in
            files(of: season, known).sorted { $0.key < $1.key }.map { item(Key(key.subject, season, $0.key), show, $0.value) }
        }
    }

    public func libraries() async throws -> [Library] { [] }
    public func homeSections() async throws -> [HomeSection] { [] }
    public func items(_ query: ItemQuery) async throws -> ItemPage { ItemPage(items: [], total: 0) }
    public func nextUp(seriesId: String?) async throws -> [MediaItem] { [] }
    public func similar(to id: String) async throws -> [MediaItem] { [] }
    public func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    public func genres(parentId: String?) async throws -> [String] { [] }

    /// The subject's cover on Bangumi; the address needs no account.
    public func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? {
        guard kind == .primary, let subject = Key(itemId)?.subject else { return nil }
        return URL(string: "https://api.bgm.tv/v0/subjects/\(subject)/image?type=medium")
    }
    public func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }

    // MARK: Playback

    public func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?,
                               subtitleStream: Int?) async throws -> PlaybackSource {
        guard let key = Key(item.ref.itemId), let season = key.season, let number = key.number else { throw Failure.gone }
        let show = try show(key.subject)
        guard let known = show.seasons[season], let file = files(of: season, known)[number] else { throw Failure.gone }
        let url = try locate(file.path).url
        // The next episode was never handed out by `episode(path:…)`, and the store may be new.
        link(key.subject, season, show)
        var source = PlaybackSource(item: self.item(key, show, file), url: url)
        source.startPosition = startPosition ?? 0
        source.duration = source.item.runtime
        return source
    }

    /// Positions and marks are in `WorkStore`; there is nobody else to tell.
    public func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
    public func setPlayed(_ itemId: String, _ played: Bool) async throws {}
    public func setFavorite(_ itemId: String, _ favorite: Bool) async throws { throw Failure.noFavorites }
}

public extension MediaItem {
    /// Downloaded by Aroha itself (`LocalShows`): already on this Mac, and on no server.
    var isLocalShow: Bool { ref.serverId == LocalShows.serverId }
}
