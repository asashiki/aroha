import Foundation
import Testing
@testable import ArohaCore

private let now = Date(timeIntervalSince1970: 1_790_000_000)
private let hour = 3600.0, length = 1440.0
private let subject = 568_244
private let folder = "药屋少女的呢喃 (2023)/Season 3"

/// A download folder, the memory file and the works, all in a directory of their own.
private struct Scratch {
    let home: URL
    var root: URL { home.appendingPathComponent("shows") }

    init() {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-local-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    func store() -> WorkStore { WorkStore(fileURL: home.appendingPathComponent("works.sqlite")) }
    func open(_ store: WorkStore) -> LocalShows {
        let shows = LocalShows(memory: home.appendingPathComponent("local_shows.json"), store: store)
        shows.root = root
        return shows
    }
    func remove() { try? FileManager.default.removeItem(at: home) }

    @discardableResult
    func add(_ path: String, size: Int = 9, date: Date = now) -> String {
        let file = root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: file.path, contents: Data(count: size), attributes: [.modificationDate: date])
        return path
    }
    @discardableResult
    func episode(_ number: String, season: Int = 3, group: String = "豌豆", date: Date = now) -> String {
        add("\(folder)/[\(group)] 药屋少女的呢喃 (2023) S0\(season)E\(number).mkv", date: date)
    }
    func link(_ path: String, to target: URL) {
        let place = root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: place.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.createSymbolicLink(at: place, withDestinationURL: target)
    }
}

private extension LocalShows {
    func play(_ path: String, _ number: Int, season: Int = 3) throws -> MediaItem {
        try episode(path: path, subject: subject, title: "药屋少女的呢喃 (2023)", season: season, number: number)
    }
    func source(_ item: MediaItem) async throws -> PlaybackSource {
        try await playbackSource(for: item, startPosition: nil, audioStream: nil, subtitleStream: nil)
    }
}

/// The same season on a media server, `number` in the server's own count.
private func copy(_ number: Int, season: Int = 3) -> MediaItem {
    var item = MediaItem(ref: ItemRef(serverId: "home", itemId: "e\(number)"), kind: .episode, title: "第 \(number) 话")
    item.seriesId = "s1"
    item.seriesTitle = "药屋少女的呢喃"
    item.seriesProviderIds = ["tmdb": "220542"]
    item.parentIndex = season
    item.index = number
    item.runtime = length
    return item
}

private func linkCopy(_ store: WorkStore, season: Int = 3, episodes: ClosedRange<Int>? = nil, offset: Int = 0) {
    let place = WorkPlace(server: "home", series: "s1", season: season)
    store.link(place, subject: subject, origin: .title, seriesTitle: "药屋少女的呢喃", seriesIDs: ["tmdb": "220542"])
    if let episodes {
        store.link(place, subject: subject, origin: .title, seriesIDs: ["tmdb": "220542"], episodes: episodes, offset: offset)
    }
}

// MARK: Identity

@Test func aDownloadIsAnEpisodeOfItsSubject() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let item = try shows.play(scratch.episode("05"), 5)
    #expect(item.kind == .episode)
    #expect(item.seriesTitle == "药屋少女的呢喃")
    // The year in the title is the first season's.
    #expect(item.year == nil)
    let series = try await shows.item(item.seriesId!)
    #expect(series.year == 2023)
    #expect(series.title == "药屋少女的呢喃")
    #expect(item.parentIndex == 3)
    #expect(item.index == 5)
    #expect(item.episodeLabel == "S3:E5")
    let match = store.match(item)
    #expect(match?.subject == subject)
    #expect(match?.episode == 5)
    // Scripts and other people in a room see the ids.
    #expect(![item.ref.itemId, item.seriesId ?? "", item.seasonId ?? ""].contains { $0.contains("/") || $0.contains("药") })
    // A chapter id of Bangumi would be looked for here.
    #expect(item.providerIds.isEmpty)
    let source = try await shows.source(item)
    #expect(source.url.isFileURL)
    #expect(source.url.lastPathComponent == "[豌豆] 药屋少女的呢喃 (2023) S03E05.mkv")
    #expect(source.item.ref == item.ref)
}

@Test func aFolderWithOnlyLaterFilesKeepsTheirNumbers() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    for number in ["08", "09", "10"] { scratch.episode(number) }
    let item = try shows.play("\(folder)/[豌豆] 药屋少女的呢喃 (2023) S03E09.mkv", 9)
    store.recordFinished(item, at: now)
    #expect(store.watchedEpisodes(subject: subject) == [9])
    let next = try await shows.episodes(seriesId: item.seriesId!, seasonId: nil).last
    #expect(next.flatMap { store.match($0) }?.episode == 10)
}

@Test(arguments: [true, false])
func aDownloadAndAServersCopyAreOneWork(serverFirst: Bool) throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let path = scratch.episode("05")
    if serverFirst {
        linkCopy(store)
        store.recordStarted(copy(5), at: now)
    }
    let item = try shows.play(path, 5)
    store.recordStarted(item, at: now)
    if !serverFirst {
        store.recordStarted(copy(5), at: now)
        linkCopy(store)
    }
    #expect(store.match(item)?.work == store.match(copy(5))?.work)
    // What the statistics group by.
    let index = store.index
    let ours = index.resolve(ViewingMedia.library(item, userID: "")), theirs = index.resolve(ViewingMedia.library(copy(5), userID: "u"))
    #expect(ours.work == theirs.work)
    #expect(ours.season == theirs.season)
    #expect(ours.episode == theirs.episode)
}

/// Records of a server that is gone have no ids. They stay with the show of that title on another server, also after
/// another season of it was played as a download.
@Test func aDownloadLeavesOldRecordsWhereTheyAre() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let old = ViewingMedia(id: "old", title: "第 5 话", kind: "episode", seriesID: "digest", seriesTitle: "药屋少女的呢喃", season: 1, episode: 5)
    store.recordStarted(copy(1, season: 1), at: now)
    let before = store.index.resolve(old)
    #expect(before.work == store.match(copy(1, season: 1))?.work)
    let item = try shows.play(scratch.episode("05"), 5)
    store.recordStarted(item, at: now)
    #expect(store.index.resolve(old) == before)
    // Nor does a record without ids belong to a download of that title alone.
    let other = Scratch()
    defer { other.remove() }
    let empty = other.store()
    _ = try other.open(empty).play(other.episode("05"), 5)
    #expect(!empty.index.resolve(old).isStored)
}

/// What may be linked to the subject of a download without asking the user.
@Test func onlySeasonsNobodyHasSettledAreOffered() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store), title = "药屋少女的呢喃", here = WorkPlace(server: "home", series: "s1", season: 3)
    #expect(store.unlinked(title: title, season: 3).isEmpty)
    store.recordFinished(copy(1), at: now)
    // The download itself is no candidate.
    let item = try shows.play(scratch.episode("05"), 5)
    #expect(store.match(item)?.work != store.match(copy(1))?.work)
    #expect(store.unlinked(title: title, season: 3) == [here])
    #expect(store.unlinked(title: "药屋少女", season: 3).isEmpty)

    store.split(here)
    #expect(store.unlinked(title: title, season: 3).isEmpty)
    #expect(store.undoCorrection(here))
    linkCopy(store)
    #expect(store.unlinked(title: title, season: 3).isEmpty)
    #expect(store.match(item)?.work == store.match(copy(1))?.work)
    #expect(store.watchedEpisodes(subject: subject) == [1])
}

@Test func aChapterThatCannotComeIsNotWaitedFor() {
    let day = 86_400.0
    func isOutOfReach(_ ep: Int, _ known: ClosedRange<Int>, of total: Int?, after days: Double = 0) -> Bool {
        BangumiChapters.isOutOfReach(ep: ep, known: Array(known), total: total, waited: days * day)
    }
    #expect(isOutOfReach(13, 1...12, of: 12))
    #expect(isOutOfReach(13, 1...8, of: 12))
    // It got one episode longer.
    #expect(!isOutOfReach(13, 1...12, of: 13))
    // Running: chapter 9 is still to be entered.
    #expect(!isOutOfReach(9, 1...8, of: 12, after: 29))
    #expect(isOutOfReach(9, 1...8, of: 12, after: 31))
    // More chapters than announced: the list counts.
    #expect(!isOutOfReach(13, 1...14, of: 12))
    for total in [nil, 0] {
        #expect(!isOutOfReach(13, 1...12, of: total, after: 29))
        #expect(isOutOfReach(13, 1...12, of: total, after: 31))
    }
}

/// Which season on a server is a subject. A wrong yes would count episodes nobody watched.
@Test func onlyAWholeSeasonIsASubject() {
    let day = 86_400.0
    func chapters(_ eps: ClosedRange<Int>, week: Int = 0, dated: Bool = true) -> [BangumiChapter] {
        eps.map { ep in
            let weeks = Double(week + ep - eps.lowerBound)
            let aired: Date? = dated ? now + weeks * 7 * day : nil
            return BangumiChapter(id: ep, ep: ep, sort: Double(ep), isMain: true, aired: aired)
        }
    }
    func isSame(_ numbers: ClosedRange<Int>, week: Int = 0, undated: Int = 0, _ chapters: [BangumiChapter]) -> Bool {
        BangumiChapters.isSame(season: numbers.enumerated().map { place, number in
            (number, place < undated ? nil : now + Double(week + place) * 7 * day + 9 * hour)
        }, in: chapters)
    }
    #expect(isSame(1...12, chapters(1...12)))
    // Still running there, or without the first files.
    #expect(isSame(1...3, chapters(1...12)))
    #expect(isSame(5...8, week: 4, chapters(1...12)))

    // Subject 373247: ep 1 is an episode 0, eight days before the server's first.
    var zeroth: [BangumiChapter] = [BangumiChapter(id: 0, ep: 1, sort: 0, isMain: true, aired: now - 8 * day)]
    for ep in 2...13 {
        let aired: Date = now + Double(ep - 2) * 7 * day
        zeroth.append(BangumiChapter(id: ep, ep: ep, sort: Double(ep - 1), isMain: true, aired: aired))
    }
    #expect(!isSame(1...12, zeroth))
    #expect(!isSame(1...1, zeroth))
    // 24 episodes there, two subjects of 12 here.
    #expect(!isSame(1...24, chapters(1...12)))
    #expect(!isSame(1...24, chapters(1...12, week: 12)))
    // Counted on from the season before.
    #expect(!isSame(13...24, chapters(1...24)))
    // Another show of that title, three years earlier.
    #expect(!isSame(1...1, week: -150, chapters(1...12)))

    #expect(isSame(1...12, undated: 5, chapters(1...12)))
    #expect(!isSame(1...12, undated: 6, chapters(1...12)))
    #expect(!isSame(1...12, chapters(1...12, dated: false)))
    // All on one day: the dates say nothing about the numbers.
    let atOnce = (1...8).map { BangumiChapter(id: $0, ep: $0, sort: Double($0), isMain: true, aired: now) }
    #expect(!BangumiChapters.isSame(season: (1...8).map { ($0, now) }, in: atOnce))
    #expect(!BangumiChapters.isSame(season: [], in: chapters(1...12)))
    #expect(!isSame(1...12, []))
}

/// The server has all seasons as one: its S1E29 is the first episode of this subject.
@Test func aServerThatCountsOnMeansTheSameEpisode() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let item = try shows.play(scratch.episode("01"), 1)
    linkCopy(store, season: 1, episodes: 29...40, offset: 28)
    store.recordFinished(copy(29, season: 1), at: now)
    #expect(store.state(of: item, server: item.user).played)
    #expect(store.watchedEpisodes(subject: subject) == [1])
}

@Test func thePositionAndLengthOfAnotherCopyCount() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    linkCopy(store)
    let path = scratch.episode("05"), before = try shows.play(path, 5)
    #expect(before.runtime == nil)
    store.recordProgress(copy(5), position: 600, duration: length, at: now)
    let item = try shows.play(path, 5)
    #expect(item.runtime == length)
    #expect(store.state(of: item, server: item.user).position == 600)
    store.recordProgress(item, position: 700, duration: length, at: now + hour)
    #expect(store.state(of: copy(5), server: UserState()).position == 700)
}

@Test func aCorrectionByTheUserStands() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let path = scratch.episode("05"), item = try shows.play(path, 5)
    store.link(WorkPlace(server: LocalShows.serverId, series: item.seriesId!, season: 3), subject: 7, origin: .manual)
    let again = try shows.play(path, 5)
    _ = try await shows.source(again)
    #expect(store.match(again)?.subject == 7)
}

@Test(arguments: [("药屋少女的呢喃 (2023)", "药屋少女的呢喃 第 3 季"), ("青之箱 第三季", "青之箱 第三季")])
func aNewWorkIsNamedAfterItsSeasonOnce(title: String, expected: String) throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    _ = try shows.episode(path: scratch.episode("05"), subject: subject, title: title, season: 3, number: 5)
    #expect(store.work(subject: subject)?.title == expected)
}

@Test func aKnownWorkKeepsItsName() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    linkCopy(store)
    store.rename(subject: subject, title: "药屋少女的呢喃 第三季", year: 2026)
    _ = try shows.play(scratch.episode("05"), 5)
    #expect(store.work(subject: subject)?.title == "药屋少女的呢喃 第三季")
}

@Test func onlyAYearAtTheEndLeavesTheName() {
    #expect(LocalShows.name("药屋少女的呢喃 (2023)") == ("药屋少女的呢喃", 2023))
    #expect(LocalShows.name("86（2021）") == ("86", 2021))
    #expect(LocalShows.name("(2023)") == ("(2023)", nil))
    #expect(LocalShows.name("乱马½ 2024") == ("乱马½ 2024", nil))
    #expect(LocalShows.name("名侦探 (1080)") == ("名侦探 (1080)", nil))
}

// MARK: Numbers in file names

@Test func theLastMarkInANameCounts() {
    func label(_ name: String) -> String { LocalShows.label(name).map { "\($0.season)/\($0.number.map(String.init) ?? "-")" } ?? "none" }
    #expect(label("[豌豆] 药屋少女的呢喃 S03E05.mkv") == "3/5")
    #expect(label("[X] S01E02 的故事 S02E11 1080p.mkv") == "2/11")
    #expect(label("番 S01E05.5.mkv") == "1/-")
    #expect(label("番 S01E05.576p.mkv") == "1/5")
    #expect(label("番 S01E1000.mkv") == "1/1000")
    #expect(label("番 05.mkv") == "none")
}

@Test(arguments: [(3, 6), (2, 5), (3, 0), (0, 5)])
func aNumberTheFileContradictsIsRefused(season: Int, number: Int) throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let path = scratch.episode("05")
    #expect(throws: LocalShows.Failure.self) { try shows.play(path, number, season: season) }
    #expect(store.work(subject: subject) == nil)
}

@Test func halfAnEpisodeIsNotTheWholeOne() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    let half = scratch.episode("05.5")
    #expect(throws: LocalShows.Failure.self) { try shows.play(half, 5) }
    let item = try shows.play(scratch.episode("06"), 6)
    let listed = try await shows.episodes(seriesId: item.seriesId!, seasonId: nil).map(\.index)
    #expect(listed == [6])
}

// MARK: Viewing history

/// A download has its identity. Its record is not read by file name, also next to a file of one's own of that show.
@Test func theHistoryCountsDownloadsByTheirIdentity() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let history = ViewingHistory(fileURL: scratch.home.appendingPathComponent("history.sqlite"))
    let downloads = try [5, 6].map { number in
        ViewingMedia.library(try shows.play(scratch.episode("0\(number)"), number), userID: "")
    }
    func watch(_ media: ViewingMedia, _ place: Int) async throws {
        let start = now.addingTimeInterval(Double(place) * hour)
        try await history.save(ViewingSegment(sessionID: UUID(), media: media, start: start, end: start.addingTimeInterval(length),
                                              wallSeconds: length, contentSeconds: length, startPosition: 0, endPosition: length,
                                              speed: 1, completed: true, timeZone: .gmt))
    }
    for (place, media) in downloads.enumerated() { try await watch(media, place) }
    let alone = try await history.summary(year: 2026, works: store.index)
    let favorites = YearReview(year: 2026, summary: alone).favorites
    let show = try #require(favorites.first)
    #expect(favorites.count == 1)
    #expect(show.episodes == 2)

    let file = ViewingMedia.external(URL(fileURLWithPath: "/tmp/[豌豆] 药屋少女的呢喃 (2023) S03E07.mkv"))
    try await watch(file, 2)
    let both = try await history.summary(year: 2026, works: store.index)
    for (media, number) in zip(downloads, [5, 6]) {
        // The record as it was saved: an episode of its subject, not what "第 5 集" reads as.
        #expect(both.media[media.id] == media)
        #expect(both.matches[media.id]?.subject == subject)
        #expect(both.matches[media.id]?.season == alone.matches[media.id]?.season)
        #expect(both.matches[media.id]?.episode == number)
        #expect(media.season == 3 && media.episode == number)
    }
    #expect(YearReview(year: 2026, summary: both).favorites.contains(show))
}

// MARK: What follows

@Test func theSeasonPlaysInOrder() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    for number in ["10", "02", "01"] { scratch.episode(number) }
    scratch.episode("03", season: 2)
    scratch.add("\(folder)/[豌豆] 药屋少女的呢喃 (2023) S03E11.mkv.part")
    scratch.add("别的番/Season 3/别的番 S03E03.mkv")
    let item = try shows.play("\(folder)/[豌豆] 药屋少女的呢喃 (2023) S03E02.mkv", 2)
    let list = try await shows.episodes(seriesId: item.seriesId!, seasonId: nil)
    #expect(list.map(\.index) == [1, 2, 10])
    // The launcher looks for what plays by its id.
    #expect(list.contains { $0.id == item.id })
    let next = try await shows.source(list[2])
    #expect(next.url.lastPathComponent.hasSuffix("S03E10.mkv"))
}

@Test func ofTwoFilesTheChosenOneOrTheNewestPlays() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    let old = scratch.episode("05", group: "旧", date: now)
    scratch.episode("05", group: "新", date: now + hour)
    scratch.episode("06", group: "新", date: now + hour)
    scratch.episode("06", group: "旧", date: now)
    let item = try shows.play(old, 5)
    let list = try await shows.episodes(seriesId: item.seriesId!, seasonId: nil)
    #expect(list.map(\.index) == [5, 6])
    let first = try await shows.source(list[0]), second = try await shows.source(list[1])
    #expect(first.url.lastPathComponent.hasPrefix("[旧]"))
    #expect(second.url.lastPathComponent.hasPrefix("[新]"))
    // The chosen one was deleted: the other is as good.
    try FileManager.default.removeItem(at: scratch.root.appendingPathComponent(old))
    let left = try await shows.source(list[0])
    #expect(left.url.lastPathComponent.hasPrefix("[新]"))
}

@Test func anIdLeadsToItsFileAfterARelaunch() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let id = try scratch.open(scratch.store()).play(scratch.episode("05"), 5).ref.itemId
    // The works are gone as well: playing links the season again.
    try FileManager.default.removeItem(at: scratch.home.appendingPathComponent("works.sqlite"))
    let store = scratch.store(), shows = scratch.open(store)
    let item = try await shows.item(id)
    #expect(item.index == 5)
    #expect(item.seriesTitle == "药屋少女的呢喃")
    let source = try await shows.source(item)
    #expect(store.match(source.item)?.subject == subject)
    let seasons = try await shows.seasons(seriesId: item.seriesId!)
    #expect(seasons.map(\.index) == [3])
    #expect(seasons.first?.ref.itemId == item.seasonId)
}

@Test(arguments: ["", "bgm", "bgm-1", "bgm0", "bgm568244-3-6", "bgm568244-4", "bgm1-3-5", "568244", "bgm568244-3-5-1", "../etc"])
func anUnknownIdIsNoItem(id: String) async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    _ = try shows.play(scratch.episode("05"), 5)
    await #expect(throws: LocalShows.Failure.self) { try await shows.item(id) }
}

// MARK: Which files

@Test func onlyFinishedVideosAreListed() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    let old = scratch.episode("04", date: now), new = scratch.episode("05", date: now + hour)
    scratch.add("\(folder)/番 S03E06.mkv.part")
    scratch.add("\(folder)/番 S03E07.mkv", size: 0)
    scratch.add("\(folder)/番 S03E07.ass")
    scratch.add("\(folder)/._番 S03E08.mkv")
    scratch.add("\(folder)/番 S03E09.mkv/inside.txt")
    let outside = scratch.home.appendingPathComponent("outside.mkv")
    try Data(count: 9).write(to: outside)
    scratch.link("\(folder)/番 S03E10.mkv", to: outside)
    let files = try shows.files()
    #expect(files.map(\.path) == [new, old])
    #expect(files.first?.size == 9)
    #expect(files.first?.date == now + hour)
}

@Test func aMissingFolderHasNoFiles() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    shows.root = scratch.home.appendingPathComponent("unplugged")
    #expect(try shows.files().isEmpty)
    shows.root = nil
    #expect(try shows.files().isEmpty)
    #expect(throws: LocalShows.Failure.self) { try shows.play("番/S03E05.mkv", 5) }
}

@Test func nothingOutsideTheFolderPlays() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    let outside = scratch.home.appendingPathComponent("outside")
    try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
    let secret = outside.appendingPathComponent("番 S03E05.mkv")
    try Data(count: 9).write(to: secret)
    let inside = scratch.episode("05")
    scratch.link("link.mkv", to: secret)
    scratch.link("folder", to: outside)
    scratch.add("番/text S03E05.txt")
    scratch.add("番/番 S03E05.mkv.part")
    scratch.add("番/empty S03E05.mkv", size: 0)
    scratch.add("番/folder S03E05.mkv/x")
    let refused: [String] = ["../outside/番 S03E05.mkv", "\(folder)/../../../outside/番 S03E05.mkv", secret.path, "/" + inside, "link.mkv",
                             "folder/番 S03E05.mkv", "./" + inside, folder + "//" + (inside as NSString).lastPathComponent, "", "番/text S03E05.txt",
                             "番/番 S03E05.mkv.part", "番/empty S03E05.mkv", "番/folder S03E05.mkv", "番/gone S03E05.mkv", inside + "\0.mkv"]
    for path in refused {
        #expect(throws: LocalShows.Failure.self, "\(path)") { try shows.play(path, 5) }
    }
    _ = try shows.play(inside, 5)
}

/// The folder can be reached through a link; only what lies below it can't be one.
@Test func theFolderItselfMayBeALink() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store()), path = scratch.episode("05")
    let link = scratch.home.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.root)
    shows.root = link
    #expect(try shows.files().map(\.path) == [path])
    _ = try shows.play(path, 5)
}

@Test func aFileSwappedForALinkNoLongerPlays() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    let path = scratch.episode("05"), item = try shows.play(path, 5)
    let outside = scratch.home.appendingPathComponent("outside.mkv")
    try Data(count: 9).write(to: outside)
    try FileManager.default.removeItem(at: scratch.root.appendingPathComponent(path))
    scratch.link(path, to: outside)
    await #expect(throws: LocalShows.Failure.self) { try await shows.source(item) }
}

// MARK: Marks

@Test func noMarkWaitsForAServerThatIsNotThere() async throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    let item = try shows.play(scratch.episode("05"), 5)
    var changes = store.watchChanges().makeAsyncIterator()
    store.recordFinished(item, at: now)
    // The Bangumi module gets it with everything it needs.
    let change = await changes.next()
    #expect(change?.items.map(\.ref) == [item.ref])
    #expect(change?.items.first?.index == 5)
    store.setWatched([item], false, at: now + hour)
    let season = try await shows.item(item.seasonId!), series = try await shows.item(item.seriesId!)
    store.setWatched([item], container: season, true, at: now + 2 * hour)
    store.setWatched([item], container: series, false, at: now + 3 * hour)
    #expect(store.pending().isEmpty)
    #expect(!store.isWaiting(item.ref))
    #expect(scratch.store().pending().isEmpty)
    // Others still get theirs.
    store.recordFinished(copy(5), at: now + 4 * hour)
    #expect(store.pending().map(\.ref) == [copy(5).ref])
}

@Test func watchedAnywhereCountsUntilItIsTakenBack() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store(), shows = scratch.open(store)
    linkCopy(store)
    store.recordFinished(try shows.play(scratch.episode("01"), 1), at: now)
    store.recordFinished(copy(2), at: now)
    var seen = copy(3)
    seen.user = UserState(played: true)
    store.noteServerState([seen], at: now)
    store.noteBangumi(subject: subject, watched: [4], known: Set(1...12), at: now)
    store.recordProgress(copy(5), position: 600, duration: length, at: now)
    #expect(store.watchedEpisodes(subject: subject) == [1, 2, 3, 4])

    for number in [1, 3, 4] { store.setWatched([copy(number)], false, at: now + hour) }
    #expect(store.watchedEpisodes(subject: subject) == [2])
    // Watched on the server once more, long after.
    seen.user = UserState(played: true, lastPlayed: now + 5 * hour)
    store.noteServerState([seen], at: now + 6 * hour)
    #expect(store.watchedEpisodes(subject: subject) == [2, 3])
    #expect(store.watchedEpisodes(subjects: [subject, 1]) == [subject: [2, 3]])
}

/// A subject that only Bangumi has told about, without any work stored for it.
@Test func bangumiAloneIsEnough() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.store()
    store.noteBangumi(subject: 9, watched: [1, 2], known: Set(1...12), at: now)
    #expect(store.watchedEpisodes(subject: 9) == [1, 2])
}

@MainActor @Test func theSourceIsNoAccount() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store())
    let servers = ServerManager(downloads: { shows })
    #expect(servers.client(LocalShows.serverId) as? LocalShows === shows)
    #expect(servers.accounts.isEmpty)
    #expect(servers.allClients.isEmpty)
}

// MARK: Unfinished files

/// The first episodes of a collection are complete long before the rest of it, and end in .mkv like finished ones.
@Test func whatIsStillDownloadingIsNeitherListedNorPlayed() throws {
    let scratch = Scratch()
    defer { scratch.remove() }
    let shows = scratch.open(scratch.store()), done = scratch.episode("05")
    let above = scratch.add(".aroha-3f9c/\(folder)/[豌豆] 药屋少女的呢喃 (2023) S03E01.mkv")
    let within = scratch.add("\(folder)/.aroha-3f9c/[豌豆] 药屋少女的呢喃 (2023) S03E02.mkv")
    #expect(try shows.files().map(\.path) == [done])
    #expect(throws: LocalShows.Failure.self) { try shows.play(above, 1) }
    #expect(throws: LocalShows.Failure.self) { try shows.play(within, 2) }
}
