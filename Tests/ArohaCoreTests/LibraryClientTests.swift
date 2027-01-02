import Foundation
import Testing
@testable import ArohaCore

private let start = Date(timeIntervalSince1970: 1_790_000_000)

private final class Scratch {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-library-\(UUID().uuidString)")
    let root: URL
    let store: WorkStore
    init(_ name: String = "disk") {
        root = home.appendingPathComponent(name)
        store = WorkStore(fileURL: home.appendingPathComponent("works.sqlite"))
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: home) }

    func add(_ path: String, day: Double = 0, size: Int = 9) {
        let file = root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: Data(count: size), attributes: [.modificationDate: start + day * 86400])
    }
    func remove(_ path: String) { try? FileManager.default.removeItem(at: root.appendingPathComponent(path)) }
    func open(_ lookup: any LibraryLookup = FakeLookup([]), files: (any LibraryFiles)? = nil, downloads: LocalShows? = nil) -> LibraryClient {
        let account = ServerAccount(id: LibraryIndex.accountPrefix + "1", kind: .folder, name: "disk", url: root.path, userId: "", userName: nil, tokenRef: nil)
        return LibraryClient(account: account, files: files ?? FolderFiles(folder: root), home: home.appendingPathComponent("library"), store: store, lookup: lookup,
                             downloads: downloads ?? LocalShows(memory: home.appendingPathComponent("none.json"), store: store))
    }
}

/// A disk with folders that fail.
private final class Shaky: LibraryFiles, @unchecked Sendable {
    private let disk: FolderFiles, lock = NSLock()
    private var failures: [String: LibraryFailure] = [:]
    init(_ root: URL) { disk = FolderFiles(folder: root) }
    func fail(_ folder: String, _ failure: LibraryFailure?) { lock.withLock { failures[folder] = failure } }
    func list(_ folder: String) async throws -> [LibraryEntry] {
        if let failure = lock.withLock({ failures[folder] }) { throw failure }
        return try await disk.list(folder)
    }
    /// Pictures wait until they are let go.
    private var isHolding = false, isWaiting = false
    func hold(_ isOn: Bool) { lock.withLock { isHolding = isOn } }
    var hasOneWaiting: Bool { lock.withLock { isWaiting } }
    func data(_ path: String) async throws -> Data {
        while lock.withLock({ isWaiting = isHolding; return isHolding }) { try await Task.sleep(for: .milliseconds(5)) }
        return try await disk.data(path)
    }
    func address(_ path: String) async throws -> LibraryAddress { try await disk.address(path) }
}

private let frieren = [LibrarySubject.show(1, "葬送的芙莉莲", 28, "2023-09-29", ["Sousou no Frieren"]), .show(2, "葬送的芙莉莲 第二季", 10, "2026-01-16")]

private extension LibraryClient {
    func all(_ kinds: [ItemKind] = [.series], _ parent: String? = nil) async throws -> [MediaItem] {
        try await items(ItemQuery(parentId: parent, kinds: kinds)).items
    }
}

@Suite struct LibraryClientTests {
    @Test func aFolderBecomesShowsAndFilms() async throws {
        let scratch = Scratch(), client = scratch.open()
        for number in 1...3 { scratch.add("Show/Season 1/Show S01E0\(number).mkv") }
        scratch.add("Show/Season 2/01.mkv")
        scratch.add("Show/Specials/Show S00E01.mkv")
        scratch.add("Show/Season 1/Show S01E01.zh.ass")
        scratch.add("Films/Dune (2021)/Dune (2021).mkv")
        scratch.add("Films/Dune (2021)/poster.jpg")
        scratch.add("Films/Dune (2021)/sample.mkv")
        scratch.add("Films/Later (2022).mkv")
        scratch.add("Films/Later (2022).mkv.aria2")
        #expect(try await client.scan())
        #expect(try await client.libraries().map(\.itemId) == ["shows", "films"])
        let show = try #require(try await client.all().first)
        #expect(show.title == "Show" && show.user.unplayedCount == 5)
        let seasons = try await client.seasons(seriesId: show.ref.itemId)
        #expect(seasons.map(\.index) == [1, 2, 0])
        let first = try await client.episodes(seriesId: show.ref.itemId, seasonId: seasons[0].ref.itemId)
        #expect(first.map(\.index) == [1, 2, 3])
        let films = try await client.all([.movie], "films")
        #expect(films.map(\.title) == ["Dune"] && films[0].year == 2021)
        #expect(client.imageURL(for: films[0], kind: .primary).map { FileManager.default.fileExists(atPath: $0.path) } == true)
        #expect(try await client.search("dune", limit: 5).map(\.title) == ["Dune"])
        let source = try await client.playbackSource(for: first[0], startPosition: nil, audioStream: nil, subtitleStream: nil)
        #expect(source.url.lastPathComponent == "Show S01E01.mkv")
        #expect(source.streams.map(\.language) == ["chi"] && source.streams.first?.deliveryURL?.lastPathComponent == "Show S01E01.zh.ass")
        // Nothing changed.
        #expect(try await !client.scan())
    }

    @Test func aRangeSitsBetweenItsNeighbours() async throws {
        let scratch = Scratch(), client = scratch.open()
        for name in ["Show S01E01-E02", "Show S01E03", "Show S01E04"] { scratch.add("Show/Season 1/\(name).mkv") }
        _ = try await client.scan()
        let show = try #require(try await client.all().first)
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        #expect(list.map(\.title) == ["第 1–2 集", "第 3 集", "第 4 集"] && list[0].index == nil)
        scratch.store.recordProgress(list[0], position: 600, duration: 2800)
        #expect(try await client.homeSections().first?.items.map(\.id) == [list[0].id])
        scratch.store.recordFinished(list[0])
        #expect(scratch.store.state(of: list[0], server: .init()).played && !scratch.store.state(of: list[1], server: .init()).played)
        #expect(try await client.nextUp(seriesId: show.ref.itemId).map(\.id) == [list[1].id])
    }

    @Test func aRestartWithoutTheDiskShowsWhatWasThere() async throws {
        let scratch = Scratch()
        scratch.add("Show/Season 1/01.mkv")
        _ = try await scratch.open().scan()
        scratch.remove("")
        let later = scratch.open()
        let show = try #require(try await later.all().first)
        let episode = try #require(try await later.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        await #expect(throws: LibraryFailure.offline) { try await later.scan() }
        #expect(try await later.all().count == 1)
        await #expect(throws: LibraryFailure.offline) {
            try await later.playbackSource(for: episode, startPosition: nil, audioStream: nil, subtitleStream: nil)
        }
    }

    @Test func aFolderThatFailsKeepsItsFiles() async throws {
        let scratch = Scratch(), web = try await LibraryWeb()
        web.add("A/Season 1/01.mkv")
        web.add("B/Season 1/01.mkv")
        let client = scratch.open(files: WebDAVFiles(address: web.address, user: "", password: ""))
        _ = try await client.scan()
        web.fail("A")
        web.remove("B/Season 1/01.mkv")
        web.add("C/Season 1/01.mkv")
        _ = try await client.scan()
        #expect(try await client.all().map(\.title).sorted() == ["A", "C"])
    }

    @Test func progressIsOneWithEveryOtherCopy() async throws {
        let scratch = Scratch(), client = scratch.open(FakeLookup(frieren, sequels: [1: [2]], starts: [2: 29]))
        for number in 27...30 { scratch.add("动漫/葬送的芙莉莲/[G] Sousou no Frieren - \(number) [1080p].mkv") }
        _ = try await client.scan()
        #expect(try await client.matchNew())
        let show = try #require(try await client.all().first)
        #expect(show.title == "葬送的芙莉莲" && client.imageURL(for: show, kind: .primary) == LocalShows.cover(1))
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        scratch.store.recordFinished(list[2])
        #expect(scratch.store.watchedEpisodes(subject: 2) == [1] && scratch.store.watchedEpisodes(subject: 1).isEmpty)
        // The same episode among the downloads of 自动追番.
        var other = MediaItem(ref: ItemRef(serverId: LocalShows.serverId, itemId: "bgm2-2-1"), kind: .episode, title: "")
        (other.seriesId, other.seriesTitle, other.parentIndex, other.index) = ("bgm2", "葬送的芙莉莲", 2, 1)
        scratch.store.link(WorkPlace(server: LocalShows.serverId, series: "bgm2", season: 2), subject: 2, origin: .server, seriesTitle: "葬送的芙莉莲")
        #expect(scratch.store.state(of: other, server: .init()).played)
        #expect(scratch.store.match(other)?.work == scratch.store.match(list[2])?.work)
        // Nobody is waiting to be told.
        #expect(scratch.store.pending().isEmpty)
        #expect(try await !client.matchNew())
    }

    /// Names without a release group say nothing about anime. The folder that was added does.
    @Test(arguments: [("番剧", true), ("disk", false)]) func theSourcesOwnFolderSaysThatItIsAnime(name: String, isMatched: Bool) async throws {
        let scratch = Scratch(name), client = scratch.open(FakeLookup(frieren))
        for number in 1...3 { scratch.add("葬送的芙莉莲/葬送的芙莉莲 - 0\(number).mkv") }
        _ = try await client.scan()
        _ = try await client.matchNew()
        let show = try #require(try await client.all().first)
        #expect((client.imageURL(for: show, kind: .primary) == LocalShows.cover(1)) == isMatched)
    }

    @Test(arguments: [(ServerKind.smb, "smb://nas/video/%E5%8A%A8%E6%BC%AB", true), (.webdav, "https://nas/dav/Anime/", true),
                      (.webdav, "https://anime.example.com", false), (.webdav, "https://anime.example.com/films", false)])
    func onlyTheFolderOfAnAddressCounts(kind: ServerKind, url: String, isAnime: Bool) {
        #expect(LibraryClient.isAnime(ServerAccount(id: "x", kind: kind, name: "", url: url, userId: "", userName: nil, tokenRef: nil)) == isAnime)
    }

    /// More files than its subject has episodes, and nothing that follows it.
    @Test func aSeasonThatOutgrewItsSubjectIsAskedForOnce() async throws {
        let lookup = FakeLookup([.show(1, "葬送的芙莉莲", 3, "2023-09-29")]), scratch = Scratch(), client = scratch.open(lookup)
        for number in 1...3 { scratch.add("动漫/葬送的芙莉莲/[G] 葬送的芙莉莲 - 0\(number) [1080p].mkv") }
        _ = try await client.scan()
        #expect(try await client.matchNew())
        scratch.add("动漫/葬送的芙莉莲/[G] 葬送的芙莉莲 - 04 [1080p].mkv")
        _ = try await client.scan()
        #expect(await client.hasNew())
        #expect(try await !client.matchNew())
        #expect(await !client.hasNew())
        let show = try #require(try await client.all().first)
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        #expect(scratch.store.match(list[0])?.subject == 1)
    }

    @Test func theDownloadFolderIsOneWithTheDownloads() async throws {
        let scratch = Scratch(), downloads = LocalShows(memory: scratch.home.appendingPathComponent("local.json"), store: scratch.store)
        downloads.root = scratch.root
        for number in 1...3 { scratch.add("药屋少女的呢喃 (2023)/Season 2/[G] 药屋少女的呢喃 (2023) S02E0\(number).mkv") }
        let played = try downloads.episode(path: "药屋少女的呢喃 (2023)/Season 2/[G] 药屋少女的呢喃 (2023) S02E01.mkv", subject: 9, title: "药屋少女的呢喃 (2023)", season: 2, number: 1)
        scratch.store.recordProgress(played, position: 600, duration: 1440)
        // Bangumi isn't asked at all.
        let lookup = FakeLookup([]), client = scratch.open(lookup, downloads: downloads)
        #expect(try await client.scan())
        let show = try #require(try await client.all().first)
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        #expect(scratch.store.state(of: list[0], server: .init()).position == 600)
        // One work and one episode, which is what the statistics count by.
        #expect(scratch.store.match(list[0]) .map { [$0.work.rawValue, "\($0.episode ?? 0)"] } == scratch.store.match(played).map { [$0.work.rawValue, "\($0.episode ?? 0)"] })
        scratch.store.recordFinished(list[0])
        #expect(scratch.store.state(of: played, server: .init()).played && scratch.store.watchedEpisodes(subject: 9) == [1])
        #expect(try await !client.matchNew())
        #expect(await lookup.words.isEmpty)
        #expect(try await !client.scan())
    }

    @Test func theUsersChoiceWinsAndStays() async throws {
        let lookup = FakeLookup([.show(21, "钢之炼金术师", 51, "2003-10-04"), .show(22, "钢之炼金术师", 64, "2009-04-05")])
        let scratch = Scratch(), client = scratch.open(lookup)
        for number in 1...3 { scratch.add("动漫/钢之炼金术师/[G] 钢之炼金术师 - 0\(number) [1080p].mkv") }
        _ = try await client.scan()
        _ = try await client.matchNew()
        let group = try #require(await client.groups(isOpen: true, words: "").first)
        #expect(group.status == .unmatched(.several) && group.candidates.count == 2 && group.files == 3)
        try await client.assign(group.id, lookup.all[1], start: nil)
        #expect(await client.openCount() == 0)
        let show = try #require(try await client.all().first)
        let episode = try #require(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        #expect(scratch.store.match(episode)?.subject == 22)
        scratch.add("动漫/钢之炼金术师/[G] 钢之炼金术师 - 04 [1080p].mkv")
        _ = try await client.scan()
        _ = try await client.matchNew()
        #expect(scratch.store.match(episode)?.subject == 22)
        // Another choice, then none.
        try await client.assign(group.id, lookup.all[0], start: nil)
        #expect(scratch.store.match(episode)?.subject == 21)
        await client.undo(group.id)
        #expect(scratch.store.match(episode)?.subject == nil)
        #expect(await client.openCount() == 1)
        await client.keep(group.id)
        #expect(await client.openCount() == 0)
        #expect(try await !client.matchNew())
    }

    @Test func aChosenStartCountsFromThere() async throws {
        let scratch = Scratch(), client = scratch.open(FakeLookup(frieren))
        for number in 29...30 { scratch.add("Frieren/[G] Frieren - \(number) [1080p].mkv") }
        _ = try await client.scan()
        let group = try #require(await client.groups(isOpen: false, words: "").first)
        try await client.assign(group.id, frieren[1], start: 29)
        let show = try #require(try await client.all().first)
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        #expect(list.map { scratch.store.match($0)?.episode } == [1, 2] && scratch.store.match(list[0])?.subject == 2)
    }

    /// Two files of one film: what is decided holds for both, and taking it back leaves nothing behind.
    @Test func aFilmsChoiceIsTakenBackWhole() async throws {
        let film = LibrarySubject.show(5, "某部电影", 1, "2020-05-01", platform: "剧场版"), wrong = LibrarySubject.show(6, "别的电影", 1, "2011-05-01", platform: "剧场版")
        let scratch = Scratch(), client = scratch.open(FakeLookup([film]))
        for size in ["1080p", "2160p"] { scratch.add("动漫/某部电影 (2020)/[G] 某部电影 (2020) [\(size)].mkv") }
        _ = try await client.scan()
        let group = try #require(await client.groups(isOpen: false, words: "").first)
        func subjects() async throws -> [Int?] {
            let films = try await client.all([.movie])
            // Playing one tells the store about it once more.
            for film in films { scratch.store.recordStarted(film) }
            return films.map { scratch.store.match($0)?.subject }
        }
        try await client.assign(group.id, wrong, start: nil)
        #expect(try await subjects() == [6, 6])
        await client.undo(group.id)
        #expect(try await subjects() == [nil, nil])
        _ = try await client.matchNew()
        #expect(try await subjects() == [5, 5])
        await client.keep(group.id)
        #expect(try await subjects() == [nil, nil])
        await client.undo(group.id)
        #expect(try await subjects() == [5, 5])
        // As the store reads it after a restart.
        let films = try await client.all([.movie]), again = WorkStore(fileURL: scratch.home.appendingPathComponent("works.sqlite"))
        #expect(films.map { again.match($0)?.subject } == [5, 5])
    }

    @Test func whatComesBeforeAChosenStartIsNothing() async throws {
        let scratch = Scratch(), client = scratch.open()
        for number in 1...30 { scratch.add("葬送的芙莉莲/[G] 葬送的芙莉莲 - \(number < 10 ? "0" : "")\(number) [1080p].mkv") }
        _ = try await client.scan()
        let group = try #require(await client.groups(isOpen: false, words: "").first)
        try await client.assign(group.id, frieren[1], start: 29)
        let show = try #require(try await client.all().first)
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        #expect(list.prefix(28).allSatisfy { scratch.store.match($0)?.subject == nil })
        #expect(list.suffix(2).map { scratch.store.match($0)?.episode } == [1, 2] && scratch.store.match(list[29])?.subject == 2)
        // Nor what comes after its end.
        scratch.add("葬送的芙莉莲/[G] 葬送的芙莉莲 - 39 [1080p].mkv")
        _ = try await client.scan()
        let last = try #require(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).last)
        #expect(last.index == 39 && scratch.store.match(last)?.subject == nil)
        await client.undo(group.id)
        #expect(list.allSatisfy { scratch.store.match($0)?.subject == nil })
    }

    /// A newer version may read or match more strictly.
    @Test func aMatchThatNoLongerHoldsIsTakenBack() async throws {
        let scratch = Scratch(), first = scratch.open(FakeLookup(frieren))
        for number in 1...3 { scratch.add("动漫/葬送的芙莉莲/[G] 葬送的芙莉莲 - 0\(number) [1080p].mkv") }
        _ = try await first.scan()
        _ = try await first.matchNew()
        let show = try #require(try await first.all().first)
        let episode = try #require(try await first.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        #expect(scratch.store.match(episode)?.subject == 1)
        await first.book.change { $0.version -= 1 }
        let second = scratch.open(FakeLookup([]))
        _ = try await second.scan()
        // Until there is an answer the last one counts.
        #expect(scratch.store.match(episode)?.subject == 1)
        _ = try await second.matchNew()
        #expect(scratch.store.match(episode)?.subject == nil)
    }

    @Test func aFileThatContradictsItsFolderReplacesNothing() async throws {
        let scratch = Scratch(), client = scratch.open(FakeLookup(frieren))
        for number in 1...3 { scratch.add("动漫/葬送的芙莉莲/Season 1/葬送的芙莉莲 S01E0\(number).mkv") }
        _ = try await client.scan()
        _ = try await client.matchNew()
        let show = try #require(try await client.all().first)
        let before = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        scratch.add("动漫/葬送的芙莉莲/Season 2/葬送的芙莉莲 S01E03.mkv", day: 9)
        _ = try await client.scan()
        let after = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        #expect(after.count == 4 && before.allSatisfy { old in after.contains { $0.id == old.id && $0.index == old.index } })
        let doubtful = try #require(after.first { $0.index == nil })
        #expect(try await client.playbackSource(for: before[2], startPosition: nil, audioStream: nil, subtitleStream: nil).url.path.contains("Season 1"))
        // Nothing to mark: it has no number.
        scratch.store.recordFinished(doubtful)
        #expect(scratch.store.watchedEpisodes(subject: 1).isEmpty)
        #expect(scratch.store.match(before[0])?.subject == 1)
    }

    /// "Show 10" is an episode because of "Show 01", also when that is long gone and everything is read anew.
    @Test(arguments: [true, false]) func anEpisodeStaysOneWithoutTheOthers(isRaised: Bool) async throws {
        let scratch = Scratch(), client = scratch.open()
        for number in 1...11 { scratch.add("Some Show \(number < 10 ? "0" : "")\(number).mkv") }
        _ = try await client.scan()
        let show = try #require(try await client.all().first)
        let last = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).suffix(2).map(\.id)
        for number in 1...9 { scratch.remove("Some Show 0\(number).mkv") }
        _ = try await client.scan()
        if isRaised { await client.book.change { $0.version -= 1 } } else {
            try Data("broken".utf8).write(to: scratch.home.appendingPathComponent("library/index.json"))
        }
        let later = scratch.open()
        _ = try await later.scan()
        #expect(try await later.episodes(seriesId: show.ref.itemId, seasonId: nil).map(\.id) == last)
    }

    @Test func filmsWithoutANameAreApart() async throws {
        let scratch = Scratch(), client = scratch.open()
        for show in ["甲剧", "乙剧"] { scratch.add("\(show)/剧场版.mkv") }
        _ = try await client.scan()
        let groups = await client.groups(isOpen: false, words: "")
        #expect(groups.count == 2 && Set(groups.map(\.id)).count == 2)
        try await client.assign(try #require(groups.first).id, .show(5, "甲", 1, "2020-01-01", platform: "剧场版"), start: nil)
        #expect(try await client.all([.movie]).compactMap { scratch.store.match($0)?.subject } == [5])
    }

    // MARK: A source that is away, or half away

    @Test func aFolderOfDiscsIsNoDisc() async throws {
        let scratch = Scratch(), client = scratch.open()
        scratch.add("BDMV/Show A/Season 1/01.mkv")
        scratch.add("Show B/Season 1/01.mkv")
        // A real one: its longest title, and what is next to it.
        scratch.add("Films/Some Film (2001)/BDMV/STREAM/00001.m2ts")
        scratch.add("Films/Some Film (2001)/BDMV/STREAM/00002.m2ts", size: 20)
        scratch.add("Films/Some Film (2001)/Other Film (2002).mkv")
        #expect(try await client.scan())
        #expect(Set(try await client.all().map(\.title)) == ["Show A", "Show B"])
        let films = try await client.all([.movie])
        #expect(Set(films.map(\.title)) == ["Some Film", "Other Film"])
        let disc = try #require(films.first { $0.title == "Some Film" })
        #expect(try await client.playbackSource(for: disc, startPosition: nil, audioStream: nil, subtitleStream: nil).url.lastPathComponent == "00002.m2ts")
    }

    @Test func onlyAMissingFolderIsGone() async throws {
        let scratch = Scratch(), files = FolderFiles(folder: scratch.root)
        scratch.add("a.mkv")
        await #expect(throws: LibraryFailure.gone) { try await files.list("missing") }
        // Any other error says nothing about what is in it.
        let error = await #expect(throws: LibraryFailure.self) { try await files.list("a.mkv") }
        #expect(error != .gone && error != .offline)
    }

    /// `.gone`: a share that dropped out and came back while it was read. `.offline`: a drive behind the server is down.
    @Test(arguments: [LibraryFailure.gone, .offline, .answer(5), .denied])
    func oneFolderThatFailsStopsNothing(failure: LibraryFailure) async throws {
        let lookup = FakeLookup(frieren), scratch = Scratch(), disk = Shaky(scratch.root), client = scratch.open(lookup, files: disk)
        for number in 1...2 { scratch.add("动漫/葬送的芙莉莲/[G] 葬送的芙莉莲 - 0\(number) [1080p].mkv") }
        scratch.add("Other/Season 1/01.mkv")
        _ = try await client.scan()
        _ = try await client.matchNew()
        #expect(await !client.book.read().index.isPartial)
        let show = try #require(try await client.all().first { $0.title == "葬送的芙莉莲" })
        let before = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        disk.fail("动漫/葬送的芙莉莲", failure)
        scratch.add("New/Season 1/01.mkv")
        #expect(try await client.scan())
        #expect(Set(try await client.all().map(\.title)) == ["葬送的芙莉莲", "Other", "New"])
        #expect(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).map(\.id) == before.map(\.id))
        #expect(before.allSatisfy { scratch.store.match($0)?.subject == 1 })
        #expect(await client.book.read().index.isPartial)
        disk.fail("动漫/葬送的芙莉莲", nil)
        _ = try await client.scan()
        #expect(await !client.book.read().index.isPartial)
    }

    /// A drive of a cloud service that the server has lost is an empty folder below its address.
    @Test func aDriveBelowTheRootThatLooksEmptyIsAway() async throws {
        let scratch = Scratch(), client = scratch.open()
        scratch.add("Drive/A/Season 1/01.mkv")
        scratch.add("B/Season 1/01.mkv")
        _ = try await client.scan()
        scratch.remove("Drive/A")
        _ = try await client.scan()
        #expect(Set(try await client.all().map(\.title)) == ["A", "B"])
        #expect(await client.book.read().index.isPartial)
        #expect(try await client.scan(byHand: true))
        #expect(try await client.all().map(\.title) == ["B"])
        #expect(await !client.book.read().index.isPartial)
    }

    @Test func aFolderThatWasDeletedIsGone() async throws {
        let scratch = Scratch(), client = scratch.open()
        scratch.add("A/Season 1/01.mkv")
        scratch.add("B/Season 1/01.mkv")
        _ = try await client.scan()
        scratch.remove("B")
        #expect(try await client.scan())
        #expect(try await client.all().map(\.title) == ["A"])
    }

    /// A folder where nothing is mounted is empty, and so is one that the user emptied.
    @Test func onlyTheUserSaysThatNothingIsLeft() async throws {
        let scratch = Scratch(), client = scratch.open(FakeLookup(frieren))
        for number in 1...2 { scratch.add("动漫/葬送的芙莉莲/[G] 葬送的芙莉莲 - 0\(number) [1080p].mkv") }
        _ = try await client.scan()
        _ = try await client.matchNew()
        let show = try #require(try await client.all().first)
        let episode = try #require(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        scratch.store.recordFinished(episode)
        scratch.remove("动漫")
        for _ in 1...2 { await #expect(throws: LibraryFailure.offline) { try await client.scan() } }
        #expect(try await scratch.open().all().map(\.ref.itemId) == [show.ref.itemId])
        #expect(scratch.store.match(episode)?.subject == 1)
        // Mounted again.
        for number in 1...2 { scratch.add("动漫/葬送的芙莉莲/[G] 葬送的芙莉莲 - 0\(number) [1080p].mkv") }
        _ = try await client.scan()
        #expect(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).first?.id == episode.id)
        #expect(scratch.store.state(of: episode, server: .init()).played)
        // Emptied, and the user says so.
        scratch.remove("动漫")
        #expect(try await client.scan(byHand: true))
        #expect(try await client.all().isEmpty)
        // Away is away, also by hand.
        scratch.add("A/Season 1/01.mkv")
        _ = try await client.scan()
        scratch.remove("")
        await #expect(throws: LibraryFailure.offline) { try await client.scan(byHand: true) }
        #expect(try await client.all().map(\.title) == ["A"])
    }

    /// The lookup is under way when the library is removed.
    @Test(arguments: ["keep", "assign", "undo"]) func whatIsDecidedDuringAScanHolds(_ decision: String) async throws {
        let scratch = Scratch(), disk = Shaky(scratch.root)
        let client = scratch.open(FakeLookup(decision == "keep" ? frieren : []), files: disk)
        for number in 1...3 { scratch.add("动漫/葬送的芙莉莲/[G] Sousou no Frieren - 0\(number) [1080p].mkv") }
        _ = try await client.scan()
        _ = try await client.matchNew()
        let show = try #require(try await client.all().first)
        let episode = try #require(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        let group = try #require(await (client.groups(isOpen: true, words: "") + client.groups(isOpen: false, words: "")).first)
        if decision == "undo" { try await client.assign(group.id, frieren[0], start: 1) }
        #expect(scratch.store.match(episode)?.subject == (decision == "assign" ? nil : 1))

        scratch.add("动漫/葬送的芙莉莲/poster.jpg")
        disk.hold(true)
        let scan = Task { try await client.scan() }
        for _ in 1...400 where !disk.hasOneWaiting { try await Task.sleep(for: .milliseconds(5)) }
        #expect(disk.hasOneWaiting)
        switch decision {
        case "keep": await client.keep(group.id)
        case "assign": try await client.assign(group.id, frieren[0], start: 1)
        default: await client.undo(group.id)
        }
        disk.hold(false)
        _ = try await scan.value
        #expect(scratch.store.match(episode)?.subject == (decision == "assign" ? 1 : nil))
    }

    @Test func aRemovedLibraryWritesNothing() async throws {
        let scratch = Scratch(), home = scratch.home.appendingPathComponent("library")
        let client = scratch.open(SlowLookup())
        scratch.add("动漫/某番/[G] 某番 - 01 [1080p].mkv")
        _ = try await client.scan()
        let work = Task { try await client.matchNew() }
        try await Task.sleep(for: .milliseconds(50))
        await client.book.close()
        try FileManager.default.removeItem(at: home)
        work.cancel()
        await #expect(throws: CancellationError.self) { try await work.value }
        #expect(!FileManager.default.fileExists(atPath: home.path))
    }

    // MARK: Lists

    @Test func anEpisodeKeepsItsFavorite() async throws {
        let scratch = Scratch(), client = scratch.open()
        scratch.add("Show/Season 1/01.mkv")
        scratch.add("Show/Specials/Show S00E01.mkv")
        scratch.add("Film (2001).mkv")
        _ = try await client.scan()
        let show = try #require(try await client.all().first)
        for episode in try await client.episodes(seriesId: show.ref.itemId, seasonId: nil) {
            try await client.setFavorite(episode.ref.itemId, true)
            #expect(try await client.item(episode.ref.itemId).user.favorite)
        }
        #expect(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).allSatisfy(\.user.favorite))
        try await client.setFavorite(try #require(try await client.all([.movie]).first).ref.itemId, true)
        #expect(try await client.homeSections().first { $0.id.hasSuffix("/films") }?.items.first?.user.favorite == true)
    }

    @Test func aSpecialLeavesTheNextEpisodeAlone() async throws {
        let scratch = Scratch(), client = scratch.open(), now = Date()
        for number in 1...4 { scratch.add("Show/Season 1/Show S01E0\(number).mkv") }
        for number in 1...2 { scratch.add("Show/Specials/Show S00E0\(number).mkv") }
        _ = try await client.scan()
        let show = try #require(try await client.all().first)
        let list = try await client.episodes(seriesId: show.ref.itemId, seasonId: nil)
        for (place, episode) in list.prefix(3).enumerated() { scratch.store.recordFinished(episode, at: now + Double(place)) }
        scratch.store.recordFinished(list[4], at: now + 60)
        #expect(try await client.nextUp(seriesId: nil).map(\.id) == [list[3].id])
        scratch.store.recordFinished(list[3], at: now + 120)
        #expect(try await client.nextUp(seriesId: nil).isEmpty)
    }

    @Test func aFilmIsSortedByTheYearItShows() async throws {
        let scratch = Scratch(), client = scratch.open(FakeLookup([.show(5, "某部电影", 1, "2019-05-01", platform: "剧场版")]))
        scratch.add("动漫/[G] 某部电影 [1080p].mkv")
        scratch.add("Old (1990).mkv")
        _ = try await client.scan()
        _ = try await client.matchNew()
        let query = ItemQuery(kinds: [.movie], sort: .premiereDate, ascending: true)
        #expect(try await client.items(query).items.map(\.year) == [1990, 2019])
        var of2019 = query
        of2019.years = [2019]
        #expect(try await client.items(of2019).total == 1)
    }

    /// Someone with films and series only has nothing to decide.
    @Test func ordinaryFilmsAndSeriesAreNotOpen() async throws {
        let lookup = FakeLookup(frieren), scratch = Scratch(), client = scratch.open(lookup)
        for name in ["Dune (2021)", "Heat (1995)", "Alien (1979)"] { scratch.add("Movies/\(name).mkv") }
        for number in 1...3 { scratch.add("The Wire/Season 1/The Wire S01E0\(number).mkv") }
        for number in 1...3 { scratch.add("动漫/没有的番/[G] 没有的番 - 0\(number) [1080p].mkv") }
        scratch.add("The Wire/Season 2/The Wire S01E09.mkv")
        _ = try await client.scan()
        #expect(await client.openCount() == 0)
        _ = try await client.matchNew()
        #expect(await client.groups(isOpen: true, words: "").map(\.title) == ["没有的番"])
        #expect(await client.groups(isOpen: false, words: "wire").count == 1)
        // Anime first, films not at all, and no name twice.
        #expect(await lookup.words.first == "没有的番")
        #expect(await !lookup.words.contains("Dune"))
        let asked = await lookup.words.count
        scratch.add("动漫/没有的番/[G] 没有的番 - 04 [1080p].mkv")
        _ = try await client.scan()
        _ = try await client.matchNew()
        #expect(await lookup.words.count == asked)
    }

    @Test func manyFilesComeInPages() async throws {
        let scratch = Scratch(), client = scratch.open()
        for number in 1...300 { scratch.add("Film \(number) (2001).mkv", day: Double(number)) }
        _ = try await client.scan()
        var query = ItemQuery(parentId: "films", kinds: [.movie], sort: .dateAdded, ascending: false, start: 120, limit: 120)
        let page = try await client.items(query)
        #expect(page.total == 300 && page.items.count == 120 && page.items.first?.title == "Film 180")
        query.start = 290
        #expect(try await client.items(query).items.count == 10)
    }

    @Test func favoritesAreKeptHere() async throws {
        let scratch = Scratch(), client = scratch.open()
        scratch.add("A (2001).mkv")
        scratch.add("B (2002).mkv")
        _ = try await client.scan()
        let film = try #require(try await client.all([.movie]).first)
        try await client.setFavorite(film.ref.itemId, true)
        var query = ItemQuery(kinds: [.movie])
        query.favoritesOnly = true
        #expect(try await scratch.open().items(query).items.map(\.title) == ["A"])
    }

    @Test func severalFoldersAreScannedInOneBatch() async throws {
        let scratch = Scratch(), client = scratch.open()
        let names = ["Alpha", "Beta", "Gamma", "Delta", "Epsilon"]
        for name in names { scratch.add("\(name)/Season 1/\(name) S01E01.mkv") }
        #expect(try await client.scan())
        #expect(try await client.all().map(\.title).sorted() == names.sorted())
    }

    @Test func nonDirectoryBdmvStreamDoesNotAbortRootScan() async throws {
        let scratch = Scratch(), client = scratch.open()
        scratch.add("BDMV/STREAM")
        scratch.add("BDMV/Extra Show/Season 1/Extra Show S01E01.mkv")
        scratch.add("Alpha/Season 1/Alpha S01E01.mkv")
        #expect(try await client.scan(byHand: true))
        #expect(Set(try await client.all().map(\.title)) == ["Alpha", "Extra Show"])
    }
}

/// Answers only when it is given up.
private struct SlowLookup: LibraryLookup {
    func search(_ words: String) async throws -> [LibrarySubject] { try await Task.sleep(for: .seconds(60)); return [] }
    func subject(_ id: Int) -> LibrarySubject? { nil }
    func chapters(_ id: Int) -> [BangumiChapter] { [] }
    func sequels(_ id: Int) -> [Int] { [] }
}

// MARK: Accounts

/// How an earlier version reads the file.
private struct OldAccount: Decodable {
    enum Kind: String, Decodable { case emby, jellyfin, plex }
    let id: String, kind: Kind
}
private struct OldBackup: Decodable { let servers: [OldAccount]? }

@MainActor @Suite struct LibraryAccountTests {
    private let home = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-accounts-\(UUID().uuidString)")
    private let library = ServerAccount(id: LibraryIndex.accountPrefix + "x", kind: .webdav, name: "nas", url: "https://nas/dav", userId: "mira", userName: "mira", tokenRef: nil)

    @Test func anEarlierVersionStillReadsItsServers() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let manager = ServerManager(folder: home)
        manager.add(ServerAccount(id: "e", kind: .emby, name: "Emby", url: "https://e", userId: "u", userName: nil, tokenRef: nil))
        try manager.addLibrary(library, password: "")
        manager.add(ServerAccount(id: "p", kind: .plex, name: "Plex", url: "https://p", userId: "u", userName: nil, tokenRef: nil))
        manager.move(fromOffsets: IndexSet(integer: 1), toOffset: 0)
        let old = try JSONDecoder().decode([OldAccount].self, from: Data(contentsOf: home.appendingPathComponent("servers.json")))
        #expect(old.map(\.id) == ["e", "p"])
        let store = WorkStore(fileURL: nil), home = home
        let again = ServerManager(folder: home, library: { account, password in
            LibraryClient.files(account, password: password).map {
                LibraryClient(account: account, files: $0, home: home, store: store, lookup: FakeLookup([]), downloads: LocalShows(memory: home, store: store))
            }
        })
        again.load()
        #expect(again.accounts.map(\.id) == [library.id, "e", "p"] && again.client(library.id) is LibraryClient)
        let backup = try SettingsBackup.exportJSON(includeServers: true, defaults: UserDefaults(suiteName: nil)!, accounts: again.accounts)
        #expect(try JSONDecoder().decode(OldBackup.self, from: backup).servers?.map(\.id) == ["e", "p"])
        again.remove(library.id)
        let last = ServerManager(folder: home)
        last.load()
        #expect(last.accounts.map(\.id) == ["e", "p"])
    }
}

/// What the views read, with the app's own center and a disk of the test's.
@MainActor @Suite struct LibraryCenterTests {
    private func settled(_ center: LibraryCenter, _ id: String) async -> LibraryState {
        for _ in 0..<500 where center.state(id).work != .idle || center.isBusy(id) { try? await Task.sleep(for: .milliseconds(10)) }
        return center.state(id)
    }

    @Test func aSourceThatLooksEmptyIsAwayUntilTheUserSaysSo() async throws {
        let scratch = Scratch(), id = LibraryIndex.accountPrefix + "1", client = scratch.open()
        let manager = ServerManager(folder: scratch.home, library: { _, _ in client })
        try manager.addLibrary(client.account, password: "")
        let center = LibraryCenter(servers: { manager })
        scratch.add("Show/Season 1/01.mkv")
        center.refresh()
        var state = await settled(center, id)
        #expect(state.shows == 1 && !state.isOffline && state.problem == nil)
        let show = try #require(try await client.all().first), episode = try #require(try await client.episodes(seriesId: show.ref.itemId, seasonId: nil).first)
        let file = await center.file(episode.ref), none = await center.file(show.ref)
        #expect(file?.path == "Show/Season 1/01.mkv" && file?.size == 9 && none == nil)
        scratch.remove("Show")
        // By itself, as at the next launch.
        let later = LibraryCenter(servers: { manager })
        later.refresh()
        state = await settled(later, id)
        #expect(state.shows == 1 && state.isOffline && state.problem == LibraryFailure.offline.errorDescription)
        // By hand, at once although it has just been tried.
        later.refresh(force: true)
        state = await settled(later, id)
        #expect(state.shows == 0 && !state.isOffline && state.problem == nil)
    }

    @Test func addingAFolderScansItsSubfolders() async throws {
        let scratch = Scratch()
        for name in ["Alpha", "Beta", "Gamma", "Delta"] { scratch.add("\(name)/Season 1/\(name) S01E01.mkv") }
        let manager = ServerManager(folder: scratch.home, library: { account, password in
            LibraryClient.files(account, password: password).map {
                LibraryClient(account: account, files: $0, home: scratch.home.appendingPathComponent("library"), store: scratch.store,
                              lookup: FakeLookup([]), downloads: LocalShows(memory: scratch.home.appendingPathComponent("none.json"), store: scratch.store))
            }
        })
        let center = LibraryCenter(servers: { manager })
        let account = try await center.add(.folder(scratch.root))
        let state = await settled(center, account.id)
        #expect(state.shows == 4 && !state.isOffline && state.problem == nil)
    }
}
