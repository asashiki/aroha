import Foundation
import Testing
import ArohaCore
@testable import ArohaPlugins
@testable import ArohaTogether

/// Answers from arrays; `hangs` never answers, whether or not it is cancelled.
private final class FakeClient: MediaServerClient, @unchecked Sendable {
    let account: ServerAccount
    var series: [MediaItem] = []
    var films: [MediaItem] = []
    var episodes: [String: [MediaItem]] = [:]
    var hangs = false
    var delay = Duration.zero
    private let lock = NSLock()
    private var stopped = 0
    var cancelled: Int { lock.withLock { stopped } }

    init(_ id: String) {
        account = ServerAccount(id: id, kind: .emby, name: id, url: "http://\(id).invalid", userId: "u", userName: nil, tokenRef: nil)
    }

    private func wait() async throws {
        if hangs {
            await withTaskCancellationHandler {
                await Task.detached { try? await Task.sleep(for: .seconds(600)) }.value
            } onCancel: {
                lock.withLock { stopped += 1 }
            }
        }
        try await Task.sleep(for: delay)
    }

    /// Adds a series with one episode per number.
    @discardableResult
    func add(_ id: String, _ title: String, ids: [String: String] = [:], seasons: [Int: [Int]]) -> [MediaItem] {
        var show = MediaItem(ref: ItemRef(serverId: account.id, itemId: id), kind: .series, title: title)
        show.providerIds = ids
        series.append(show)
        let list = seasons.sorted { $0.key < $1.key }.flatMap { season, numbers in
            numbers.map { number in
                var item = MediaItem(ref: ItemRef(serverId: account.id, itemId: "\(id)-\(season)-\(number)"), kind: .episode,
                                     title: "E\(number)")
                item.seriesId = id
                item.seriesTitle = title
                item.parentIndex = season
                item.index = number
                item.seriesProviderIds = ids
                return item
            }
        }
        episodes[id] = list
        return list
    }

    func film(_ id: String, _ title: String, ids: [String: String] = [:]) {
        var item = MediaItem(ref: ItemRef(serverId: account.id, itemId: id), kind: .movie, title: title)
        item.providerIds = ids
        films.append(item)
    }

    func search(_ term: String, limit: Int) async throws -> [MediaItem] {
        try await wait()
        return (series + films).filter { $0.title.localizedCaseInsensitiveContains(term) }
    }

    func items(_ query: ItemQuery) async throws -> ItemPage {
        try await wait()
        let all = (series + films).filter { query.kinds.contains($0.kind) }
        return ItemPage(items: Array(all.dropFirst(query.start).prefix(query.limit)), total: all.count)
    }

    func item(_ id: String) async throws -> MediaItem {
        try await wait()
        guard let item = (series + films).first(where: { $0.ref.itemId == id }) else { throw MediaServerError.http(404, nil) }
        return item
    }

    func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] {
        try await wait()
        return episodes[seriesId] ?? []
    }

    private var no: MediaServerError { .unsupported("test") }
    func libraries() async throws -> [Library] { throw no }
    func homeSections() async throws -> [HomeSection] { throw no }
    func children(of id: String) async throws -> [MediaItem] { throw no }
    func seasons(seriesId: String) async throws -> [MediaItem] { throw no }
    func nextUp(seriesId: String?) async throws -> [MediaItem] { throw no }
    func similar(to id: String) async throws -> [MediaItem] { throw no }
    func genres(parentId: String?) async throws -> [String] { throw no }
    func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? { nil }
    func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }
    func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource { throw no }
    func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
    func setPlayed(_ itemId: String, _ played: Bool) async throws {}
    func setFavorite(_ itemId: String, _ favorite: Bool) async throws {}
}

@MainActor
struct TogetherMatchTests {
    private let store = WorkStore(fileURL: nil)

    private func library(_ clients: [FakeClient], limit: Duration = .seconds(5),
                         scheduled: [String: (series: String, season: Int)] = [:],
                         chapters: [BangumiChapter] = []) -> TogetherMatch.Library {
        TogetherMatch.Library(
            servers: clients.map { TogetherMatch.Server(name: $0.account.name, client: $0) }, store: store,
            scheduled: { _, server in scheduled[server] }, chapters: { _ in chapters }, limit: limit,
            grace: .milliseconds(300))
    }

    private func link(_ server: String, _ series: String, season: Int?, subject: Int,
                      episodes: ClosedRange<Int>? = nil, offset: Int = 0) {
        #expect(store.link(WorkPlace(server: server, series: series, season: season), subject: subject, origin: .manual,
                           title: "T", episodes: episodes, offset: offset))
    }

    private func same(_ found: TogetherMatch.Found) -> String? {
        if case .same(let item) = found { item.id } else { nil }
    }

    private func perhaps(_ found: TogetherMatch.Found) -> [TogetherCandidate] {
        if case .perhaps(let list) = found { list } else { [] }
    }

    private func isNone(_ found: TogetherMatch.Found) -> Bool {
        if case .none = found { true } else { false }
    }

    // MARK: Describing

    /// A friend hears which work it is, and finds it in a library of their own. Nothing about where the file is.
    @Test func aFileOfALibraryIsNamedByItsWork() async throws {
        let own = "aroha-library-1234"
        var item = MediaItem(ref: ItemRef(serverId: own, itemId: "0a1b-2-3"), kind: .episode, title: "E3")
        (item.seriesId, item.seriesTitle, item.parentIndex, item.index) = ("0a1b", "Show", 2, 3)
        item.path = "/Volumes/nas/private/[Group] Show S2 - 03.mkv"
        link(own, "0a1b", season: 2, subject: 20)
        let media = TogetherMatch.media(for: item, in: store)
        #expect(media.bangumi == .init(subject: 20, episode: 3))
        let told = String(decoding: try JSONEncoder().encode(media), as: UTF8.self)
        #expect(["aroha-library", "0a1b", "Volumes", "private", "Group", "mkv"].allSatisfy { !told.contains($0) }, "\(told)")

        let friend = FakeClient("emby"), copies = friend.add("s", "Другое имя", seasons: [2: [2, 3]])
        link("emby", "s", season: 2, subject: 20)
        #expect(same(await TogetherMatch.find(media, in: library([friend]))) == copies[1].id)
    }

    @Test func bangumiNumberIsTheOneInsideTheSubject() {
        let client = FakeClient("a")
        let own = client.add("s", "Show", ids: ["Tmdb": "100"], seasons: [2: [3]])
        link("a", "s", season: 2, subject: 20)
        let media = TogetherMatch.media(for: own[0], in: store)
        #expect(media.title == "Show" && media.episode == 3)
        #expect(media.bangumi == .init(subject: 20, episode: 3))
        #expect(media.tmdb == .tv(id: 100, season: 2, episode: 3))

        // One long season on the server, the second half being its own subject.
        let joined = client.add("j", "Joined", seasons: [1: [30]])
        link("a", "j", season: 1, subject: 10)
        link("a", "j", season: 1, subject: 20, episodes: 29...38, offset: 28)
        #expect(TogetherMatch.media(for: joined[0], in: store).bangumi == .init(subject: 20, episode: 2))
    }

    @Test func specialsHaveNoBangumiNumberAndFilmsAreEpisodeOne() {
        let client = FakeClient("a")
        let own = client.add("s", "Show", ids: ["tmdb": "100", "bangumi": "20"], seasons: [0: [1], 1: [1]])
        #expect(TogetherMatch.media(for: own[1], in: store).bangumi == .init(subject: 20, episode: 1))
        let special = TogetherMatch.media(for: own[0], in: store)
        #expect(special.bangumi == nil && special.tmdb == .tv(id: 100, season: 0, episode: 1))

        client.film("f", "Film", ids: ["TMDB": "12", "Bangumi": "5"])
        let film = TogetherMatch.media(for: client.films[0], in: store)
        #expect(film.bangumi == .init(subject: 5, episode: 1) && film.tmdb == .movie(id: 12) && film.episode == nil)
    }

    @Test func idsSeenBeforeFillWhatAListLeavesOut() {
        let client = FakeClient("a")
        var item = client.add("s", "Show", ids: ["tmdb": "100"], seasons: [1: [2]])[0]
        store.ensure(item)
        item.seriesProviderIds = nil
        #expect(TogetherMatch.media(for: item, in: store).tmdb == .tv(id: 100, season: 1, episode: 2))
    }

    @Test func fileNames() {
        let cases: [(String, String, Int?)] = [
            ("/v/[Group] Title - 03 [1080p].mkv", "Title", 3),
            ("/v/Title S01E03.mkv", "Title", 3),
            ("/v/Title 第3话.mp4", "Title", 3),
            ("/v/Some.Title.S02E11.1080p.WEB-DL.mkv", "Some Title", 11),
            ("/v/[Group][Title][03v2][1080p].mp4", "Title", 3),
            ("/v/【字幕组】葬送的芙莉莲 第 12 話.mp4", "葬送的芙莉莲", 12),
            ("/v/Title/Season 1/03.mkv", "Title", 3),
            ("/v/Title EP07.mkv", "Title", 7),
            ("/v/Title - 1071.mkv", "Title", 1071),
            ("/v/Toy Story 3.mkv", "Toy Story 3", nil),
            ("/v/Blade Runner 2049 (2017) [2160p].mkv", "Blade Runner 2049", nil),
            ("/v/Film.Name.2019.1080p.BluRay.x265.mkv", "Film Name", nil),
        ]
        for (path, title, episode) in cases {
            let media = TogetherMatch.media(forFile: URL(fileURLWithPath: path))
            #expect(media.title == title && media.episode == episode, "\(path) → \(media.title) \(String(describing: media.episode))")
        }
    }

    /// Empty files are enough: only the names are read. The folder is reached through a symbolic link.
    private func folder(_ names: [String]) throws -> URL {
        let root = URL(fileURLWithPath: "/tmp/aroha-together/files/\(UUID().uuidString)")
        let real = root.appendingPathComponent("real/videos")
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        for name in names { try Data().write(to: real.appendingPathComponent(name)) }
        let link = root.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: root.appendingPathComponent("real"))
        return link.appendingPathComponent("videos")
    }

    /// The hit's name, or its whole address when that is not under the folder as it was given.
    private func next(_ episode: Int?, after chosen: String, in names: [String], chosenFor: Int? = 1) async throws -> String? {
        let dir = try folder(names)
        let hit = await TogetherMatch.file(for: WatchMedia(title: "葬送的芙莉莲", episode: episode),
                                           beside: dir.appendingPathComponent(chosen),
                                           chosenFor: WatchMedia(title: "葬送的芙莉莲", episode: chosenFor))
        return hit.map { $0 == dir.appendingPathComponent($0.lastPathComponent) ? $0.lastPathComponent : $0.absoluteString }
    }

    @Test func nextEpisodeBesideTheChosenFile() async throws {
        let names = ["[A] Frieren - 01 [1080p].mkv", "[A] Frieren - 02 [1080p].mkv", "[A] Frieren - 02 [1080p].ass",
                     "[A] Other - 02 [1080p].mkv", "[A] Frieren - 03 [720p].mp4"]
        #expect(try await next(2, after: names[0], in: names) == names[1])
        #expect(try await next(3, after: names[0], in: names) == names[4])
        #expect(try await next(4, after: names[0], in: names) == nil)
        #expect(try await next(nil, after: names[0], in: names) == nil)
        #expect(try await next(2, after: "Frieren.mkv", in: ["Frieren.mkv", names[1]]) == nil)
    }

    @Test func severalVersionsGoByGroupAndResolution() async throws {
        let names = ["[A] Show - 01 [1080p].mkv", "[A] Show - 02 [720p].mkv", "[A] Show - 02 [1080p].mkv",
                     "[B] Show - 02 [1080p].mkv", "[B] Show - 03 [1080p].mkv", "[C] Show - 03 [1080p].mkv"]
        #expect(try await next(2, after: names[0], in: names) == names[2])
        #expect(try await next(3, after: names[0], in: names) == nil)
    }

    @Test func seasonsAndNumbersThatGoOn() async throws {
        let names = ["Show S01E01.mkv", "Show S02E01.mkv", "Show S02E02.mkv"]
        #expect(try await next(2, after: names[1], in: names) == names[2])
        // The viewer's 13 was the room's 1.
        let counted = ["Show - 13.mkv", "Show - 14.mkv", "Show - 02.mkv"]
        #expect(try await next(2, after: counted[0], in: counted) == counted[1])
        // Another season or show: how its numbers relate is unknown.
        let dir = try folder(names)
        let first = WatchMedia(title: "Show", episode: 1, tmdb: .tv(id: 1, season: 1, episode: 1))
        let second = WatchMedia(title: "Show", episode: 2, tmdb: .tv(id: 1, season: 2, episode: 2))
        #expect(await TogetherMatch.file(for: second, beside: dir.appendingPathComponent(names[0]), chosenFor: first) == nil)
        let other = WatchMedia(title: "Else", episode: 2)
        #expect(await TogetherMatch.file(for: other, beside: dir.appendingPathComponent(names[1]),
                                         chosenFor: WatchMedia(title: "Show", episode: 1)) == nil)
    }

    @Test func withoutAServerNothingIsFoundAtOnce() async {
        let start = ContinuousClock.now
        #expect(isNone(await TogetherMatch.find(wanted, in: library([], limit: .seconds(30)))))
        #expect(ContinuousClock.now - start < .seconds(1))
    }

    // MARK: Finding

    private let wanted = WatchMedia(title: "Show", episode: 2, bangumi: .init(subject: 20, episode: 2),
                                    tmdb: .tv(id: 100, season: 2, episode: 2))

    @Test func bangumiLinkComesBeforeTMDB() async {
        let byID = FakeClient("a"), linked = FakeClient("b")
        byID.add("s", "Show", ids: ["tmdb": "100"], seasons: [2: [1, 2]])
        linked.add("x", "别的名字", seasons: [1: [1, 2], 2: [1, 2]])
        linked.delay = .milliseconds(30)
        link("b", "x", season: 2, subject: 20)
        #expect(same(await TogetherMatch.find(wanted, in: library([byID, linked]))) == "b/x-2-2")
    }

    @Test func scheduleCardLookupLeadsToTheEpisode() async {
        let client = FakeClient("a")
        let own = client.add("x", "别的名字", seasons: [2: [1, 2]])
        var lookup = library([client])
        lookup.scheduled = { [store] _, _ in
            // Opening a card links the season it resolved.
            store.link(WorkPlace(server: "a", series: "x", season: 2), subject: 20, origin: .title)
            return ("x", 2)
        }
        #expect(same(await TogetherMatch.find(wanted, in: lookup)) == own[1].id)
    }

    @Test func numbersThatCountOnMeetNumbersFromOne() async {
        let chapters = (1...3).map { BangumiChapter(id: $0, ep: $0, sort: Double($0 + 28), isMain: true) }
        let countsOn = FakeClient("a")
        countsOn.add("s", "Show", seasons: [2: [29, 30]])
        link("a", "s", season: 2, subject: 20)
        let fromOne = WatchMedia(title: "Other", episode: 2, bangumi: .init(subject: 20, episode: 2))
        #expect(same(await TogetherMatch.find(fromOne, in: library([countsOn], chapters: chapters))) == "a/s-2-30")

        let startsAtOne = FakeClient("b")
        startsAtOne.add("t", "Show", seasons: [2: [1, 2]])
        link("b", "t", season: 2, subject: 20)
        let on = WatchMedia(title: "Other", episode: 30, bangumi: .init(subject: 20, episode: 30))
        #expect(same(await TogetherMatch.find(on, in: library([startsAtOne], chapters: chapters))) == "b/t-2-2")
    }

    @Test func tmdbFindsTheSameSeasonAndEpisodeUnderAnyName() async {
        let client = FakeClient("a")
        client.add("n", "Show", ids: ["tmdb": "999"], seasons: [2: [2]])
        client.add("s", "ショー", ids: ["Tmdb": "100"], seasons: [1: [2], 2: [2]])
        #expect(same(await TogetherMatch.find(wanted, in: library([client]))) == "a/s-2-2")
    }

    @Test func specialsAndFilmsByTMDB() async {
        let client = FakeClient("a")
        client.add("s", "Show", ids: ["tmdb": "100"], seasons: [0: [1], 1: [1]])
        client.film("f", "电影", ids: ["tmdb": "12"])
        let special = WatchMedia(title: "Show", episode: 1, tmdb: .tv(id: 100, season: 0, episode: 1))
        #expect(same(await TogetherMatch.find(special, in: library([client]))) == "a/s-0-1")
        let film = WatchMedia(title: "Film", tmdb: .movie(id: 12))
        #expect(same(await TogetherMatch.find(film, in: library([client]))) == "a/f")
    }

    @Test func filmByBangumi() async {
        let client = FakeClient("a")
        client.film("f", "电影", ids: ["bangumi": "5"])
        store.ensure(client.films[0])
        let film = WatchMedia(title: "Film", bangumi: .init(subject: 5, episode: 1))
        #expect(same(await TogetherMatch.find(film, in: library([client]))) == "a/f")
    }

    @Test func titleAloneIsOnlyPerhaps() async {
        let client = FakeClient("家里")
        client.add("s", "Show！", seasons: [1: [1, 2], 2: [1, 2]])
        client.add("o", "Show Time", seasons: [1: [2]])
        let file = WatchMedia(title: "show", episode: 2)
        let found = perhaps(await TogetherMatch.find(file, in: library([client])))
        #expect(found.map(\.item.id) == ["家里/s-1-2", "家里/s-2-2"])
        #expect(found.first?.source == "家里" && found.last?.title == "Show！ 第 2 季第 2 集")
    }

    @Test func seasonInATitleMeetsASeasonInsideASeries() async {
        let folded = FakeClient("a"), apart = FakeClient("b")
        folded.add("s", "葬送的芙莉莲", seasons: [1: [3], 2: [3]])
        apart.add("one", "葬送的芙莉莲", seasons: [1: [3]])
        apart.add("two", "葬送的芙莉莲 第二季", seasons: [1: [3]])
        let media = WatchMedia(title: "葬送的芙莉莲 第二季", episode: 3)
        let found = perhaps(await TogetherMatch.find(media, in: library([folded, apart])))
        #expect(found.map(\.item.id).filter { $0.hasPrefix("a/") } == ["a/s-2-3"])
        #expect(found.map(\.item.id).contains("b/two-1-3"))
    }

    @Test func anotherEpisodeNumberOrTheWrongSeasonIsNothing() async {
        let client = FakeClient("a")
        client.add("s", "Show", ids: ["tmdb": "100"], seasons: [1: [1, 2]])
        #expect(isNone(await TogetherMatch.find(WatchMedia(title: "Show", episode: 9), in: library([client]))))
        #expect(isNone(await TogetherMatch.find(wanted, in: library([client]))))
    }

    @Test func aHangingServerDoesNotHoldUpAnAnswer() async {
        let hung = FakeClient("a"), good = FakeClient("b")
        hung.hangs = true
        good.add("s", "Show", ids: ["tmdb": "100"], seasons: [2: [2]])
        let start = ContinuousClock.now
        #expect(same(await TogetherMatch.find(wanted, in: library([hung, good], limit: .seconds(30)))) == "b/s-2-2")
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func aHangingServerIsGivenUpAfterTheLimit() async {
        let hung = FakeClient("a"), good = FakeClient("b")
        hung.hangs = true
        good.add("s", "Show", seasons: [1: [2]])
        let start = ContinuousClock.now
        let media = WatchMedia(title: "Show", episode: 2)
        let found = perhaps(await TogetherMatch.find(media, in: library([hung, good], limit: .milliseconds(400))))
        #expect(found.map(\.item.id) == ["b/s-1-2"])
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func cancellingStopsTheRequests() async throws {
        let hung = FakeClient("a")
        hung.hangs = true
        let lookup = library([hung], limit: .seconds(30))
        let start = ContinuousClock.now
        let task = Task { isNone(await TogetherMatch.find(wanted, in: lookup)) }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        #expect(await task.value)
        try await Task.sleep(for: .milliseconds(50))
        #expect(hung.cancelled > 0)
        #expect(ContinuousClock.now - start < .seconds(5))
    }
}
