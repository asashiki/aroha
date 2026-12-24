import Foundation
import Testing
@testable import ArohaCore

private let now = Date(timeIntervalSince1970: 1_790_000_000)
private let hour = 3600.0

private struct Scratch {
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("aroha-sync-\(UUID().uuidString)")
    func open() -> WorkStore { WorkStore(fileURL: folder.appendingPathComponent("works.sqlite")) }
    func remove() { try? FileManager.default.removeItem(at: folder) }
}

private struct Write: Equatable {
    let item: String
    let played: Bool
}

/// What WatchSync does with a server: read the item, then maybe write its mark.
enum SyncStep: CaseIterable { case reading, writing }

/// Keeps showing what it was given, whatever is written, so a write sent twice shows up twice.
private actor FakeServer: MediaServerClient {
    nonisolated let account: ServerAccount
    private(set) var writes: [Write] = []
    private var catalog: [String: MediaItem] = [:]
    private var failure: (step: SyncStep, error: MediaServerError)?
    private var hook: (step: SyncStep, run: @Sendable () -> Void)?
    private var isHanging = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    init(_ id: String, user: String = "u", _ items: MediaItem...) {
        account = ServerAccount(id: id, kind: .emby, name: id, url: "https://example.invalid", userId: user, userName: nil,
                                tokenRef: nil)
        for item in items { catalog[item.ref.itemId] = item }
    }

    func show(_ item: MediaItem, played: Bool, lastPlayed: Date? = nil) {
        var item = item
        item.user = UserState(played: played, lastPlayed: lastPlayed)
        catalog[item.ref.itemId] = item
    }

    func fail(_ step: SyncStep, _ error: MediaServerError) { failure = (step, error) }
    func recover() { failure = nil }

    /// Runs once during that step. The server is gone right after it.
    func interrupt(_ step: SyncStep, _ run: @escaping @Sendable () -> Void) { hook = (step, run) }

    func hang() { isHanging = true }
    func timeOut() {
        isHanging = false
        failure = (.reading, .network("timeout"))
        for continuation in waiting { continuation.resume() }
        waiting = []
    }

    private func reach(_ step: SyncStep) throws {
        if let failure, failure.step == step { throw failure.error }
        guard let hook, hook.step == step else { return }
        self.hook = nil
        hook.run()
        failure = (.reading, .network("gone"))
    }

    func item(_ id: String) async throws -> MediaItem {
        if isHanging { await withCheckedContinuation { waiting.append($0) } }
        try reach(.reading)
        guard let item = catalog[id] else { throw MediaServerError.http(404, nil) }
        return item
    }

    func setPlayed(_ itemId: String, _ played: Bool) async throws {
        try reach(.writing)
        writes.append(Write(item: itemId, played: played))
    }

    func libraries() async throws -> [Library] { [] }
    func homeSections() async throws -> [HomeSection] { [] }
    func items(_ query: ItemQuery) async throws -> ItemPage { ItemPage(items: [], total: 0) }
    func children(of id: String) async throws -> [MediaItem] { [] }
    func seasons(seriesId: String) async throws -> [MediaItem] { [] }
    func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] { [] }
    func nextUp(seriesId: String?) async throws -> [MediaItem] { [] }
    func similar(to id: String) async throws -> [MediaItem] { [] }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func genres(parentId: String?) async throws -> [String] { [] }
    nonisolated func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? { nil }
    nonisolated func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }
    func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?,
                        subtitleStream: Int?) async throws -> PlaybackSource {
        throw MediaServerError.unsupported("test")
    }
    func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
    func setFavorite(_ itemId: String, _ favorite: Bool) async throws {}
}

private func makeSync(_ store: WorkStore, _ servers: FakeServer...) -> WatchSync {
    let clients = Dictionary(uniqueKeysWithValues: servers.map { ($0.account.id, $0) })
    return WatchSync(store: store) { clients[$0] }
}

private func episode(_ number: Int, on server: String = "home") -> MediaItem {
    var item = MediaItem(ref: ItemRef(serverId: server, itemId: "e\(number)"), kind: .episode, title: "第 \(number) 话")
    item.seriesId = "s1"
    item.seriesTitle = "旅"
    item.seriesProviderIds = ["tmdb": "209867"]
    item.parentIndex = 1
    item.index = number
    item.runtime = 1440
    return item
}

private let series = MediaItem(ref: ItemRef(serverId: "home", itemId: "s1"), kind: .series, title: "旅")

// MARK: What is sent

@Test func aFinishedEpisodeIsSentOnce() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(3))
    let sync = makeSync(store, server)
    store.recordFinished(episode(3), at: now)
    let first = await sync.flush(server: "home")
    let second = await sync.flush()
    let writes = await server.writes
    #expect(first)
    #expect(second)
    #expect(writes == [Write(item: "e3", played: true)])
    #expect(store.pending().isEmpty)
}

@Test func aMarkTheServerAlreadyHasIsNotSentAgain() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home")
    await server.show(episode(3), played: true, lastPlayed: now)
    await server.show(series, played: true)
    store.recordFinished(episode(3), at: now)
    store.setWatched([episode(4), episode(5)], container: series, true, at: now)
    let done = await makeSync(store, server).flush(server: "home")
    let writes = await server.writes
    #expect(done)
    #expect(writes.isEmpty)
    #expect(store.pending().isEmpty)
}

/// "Not played" on a series only says that some episode is left, and on an episode it can hide a saved position.
@Test func takingAMarkBackIsAlwaysSent() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", series, episode(3))
    let sync = makeSync(store, server)
    store.setWatched([episode(4), episode(5)], container: series, false, at: now)
    _ = await sync.flush(server: "home")
    store.setWatched([episode(3)], false, at: now)
    _ = await sync.flush(server: "home")
    let writes = await server.writes
    #expect(writes == [Write(item: "s1", played: false), Write(item: "e3", played: false)])
    #expect(store.pending().isEmpty)
}

@Test func aWholeSeriesIsOneWrite() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", series, episode(3), episode(4))
    // An earlier mark on one of its episodes still waits.
    store.recordFinished(episode(3), at: now)
    store.setWatched([episode(3), episode(4)], container: series, true, at: now + hour)
    _ = await makeSync(store, server).flush(server: "home")
    let writes = await server.writes
    #expect(writes == [Write(item: "s1", played: true)])
}

@Test func onlyFinishingAndMarkingWriteToAServer() {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let place = WorkPlace(server: "home", series: "s1", season: 1)
    var played = episode(3)
    played.user = UserState(played: true, lastPlayed: now)
    store.ensure(played)
    store.recordStarted(played, at: now)
    store.recordProgress(played, position: 1400, duration: 1440, at: now)
    store.noteServerState([played, episode(4)], at: now)
    store.link(place, subject: 400_602, origin: .manual)
    store.noteBangumi(subject: 400_602, watched: [3, 4], known: [3, 4, 5], at: now)
    store.setWatched(subject: 400_602, episode: 5, true, at: now)
    store.importFinished([(media: ViewingMedia.library(episode(6), userID: "u"), date: now, watched: true)])
    _ = store.state(of: played, server: played.user)
    store.undoCorrection(place)
    store.forgetBangumi()
    let before = store.pending()
    store.recordFinished(episode(7), at: now)
    store.setWatched([episode(8)], false, at: now)
    let after = store.pending().map(\.ref.itemId)
    #expect(before.isEmpty)
    #expect(after == ["e7", "e8"])
}

// MARK: Trouble

@Test(arguments: [MediaServerError.network("offline"), .http(500, nil), .http(401, nil)], SyncStep.allCases)
func aFailedMarkWaitsAndIsSentOnceLater(error: MediaServerError, step: SyncStep) async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let server = FakeServer("home", episode(3))
    await server.fail(step, error)
    let store = scratch.open()
    store.recordFinished(episode(3), at: now)
    let offline = await makeSync(store, server).flush(server: "home")
    #expect(!offline)
    #expect(store.pending().map(\.watched) == [true])

    // The next launch.
    await server.recover()
    let reopened = scratch.open()
    let sync = makeSync(reopened, server)
    let online = await sync.flush()
    _ = await sync.flush()
    let writes = await server.writes
    #expect(online)
    #expect(writes == [Write(item: "e3", played: true)])
    #expect(reopened.pending().isEmpty)
}

@Test(arguments: SyncStep.allCases)
func aNewerMarkDuringTheRequestIsNotLost(step: SyncStep) async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(3))
    let sync = makeSync(store, server)
    store.recordFinished(episode(3), at: now)
    await server.interrupt(step) { store.setWatched([episode(3)], false, at: now + hour) }
    let interrupted = await sync.flush(server: "home")
    let waiting = store.pending().map(\.watched)
    await server.recover()
    let done = await sync.flush(server: "home")
    let writes = await server.writes.map(\.played)
    #expect(!interrupted)
    #expect(waiting == [false])
    #expect(done)
    // Once replaced, the old mark is not worth sending any more.
    #expect(writes == (step == .reading ? [false] : [true, false]))
    #expect(store.pending().isEmpty)
}

@Test(arguments: [true, false])
func aNewerPlayOnTheServerDropsARetry(watched: Bool) async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(3))
    let sync = makeSync(store, server)
    await server.fail(.reading, .network("offline"))
    store.setWatched([episode(3)], watched, at: now)
    _ = await sync.flush(server: "home")
    await server.recover()
    await server.show(episode(3), played: !watched, lastPlayed: now + hour)
    let done = await sync.flush(server: "home")
    let writes = await server.writes
    #expect(done)
    #expect(writes.isEmpty)
    #expect(store.pending().isEmpty)
}

@Test func playingItInArohaMeanwhileDoesNotDropARetry() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(3))
    let sync = makeSync(store, server)
    await server.fail(.reading, .network("offline"))
    store.recordFinished(episode(3), at: now)
    _ = await sync.flush(server: "home")
    await server.recover()
    store.recordProgress(episode(3), position: 300, duration: 1440, at: now + hour)
    await server.show(episode(3), played: false, lastPlayed: now + hour + 10)
    _ = await sync.flush(server: "home")
    let writes = await server.writes
    #expect(writes == [Write(item: "e3", played: true)])
}

/// The same for a whole season or series, where the server shows its latest play of any episode.
@Test(arguments: [ItemKind.series, .season])
func playingAnEpisodeInArohaDoesNotDropItsSeason(kind: ItemKind) async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    var whole = MediaItem(ref: ItemRef(serverId: "home", itemId: kind == .series ? "s1" : "season1"), kind: kind, title: "旅")
    if kind == .season { (whole.seriesId, whole.index) = ("s1", 1) }
    let server = FakeServer("home", whole)
    let sync = makeSync(store, server)
    await server.fail(.reading, .network("offline"))
    store.setWatched([episode(3), episode(4)], container: whole, true, at: now)
    _ = await sync.flush(server: "home")
    await server.recover()
    store.recordProgress(episode(5), position: 300, duration: 1440, at: now + hour)
    await server.show(whole, played: false, lastPlayed: now + hour + 10)
    _ = await sync.flush(server: "home")
    let sent = await server.writes
    #expect(sent == [Write(item: whole.ref.itemId, played: true)])

    // Another season says nothing about this one: that play happened elsewhere.
    var other = episode(1)
    other.parentIndex = 2
    await server.fail(.reading, .network("offline"))
    store.setWatched([episode(3), episode(4)], container: whole, true, at: now + 2 * hour)
    _ = await sync.flush(server: "home")
    await server.recover()
    store.recordProgress(other, position: 300, duration: 1440, at: now + 3 * hour)
    await server.show(whole, played: false, lastPlayed: now + 3 * hour)
    let done = await sync.flush(server: "home")
    let count = await server.writes.count
    #expect(done)
    #expect(count == (kind == .series ? 2 : 1))
}

/// Finished here while this server was away, then marked on another server's copy.
@Test(arguments: [true, false])
func aLaterOppositeDecisionElsewhereDropsAWaitingMark(watchedLater: Bool) async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(3))
    let sync = makeSync(store, server)
    await server.fail(.reading, .network("offline"))
    store.recordFinished(episode(3), at: now)
    _ = await sync.flush(server: "home")
    store.setWatched([episode(3, on: "attic")], watchedLater, at: now + hour)
    await server.recover()
    let done = await sync.flush(server: "home")
    let writes = await server.writes
    #expect(done)
    #expect(writes == (watchedLater ? [Write(item: "e3", played: true)] : []))
    #expect(store.pending(server: "home").isEmpty)
}

@Test func aMarkWaitsForTheUserItBelongsTo() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let mine = FakeServer("home", user: "me", episode(3)), theirs = FakeServer("home", user: "guest", episode(3), episode(4))
    var store = scratch.open()
    store.recordFinished(episode(3), at: now)
    await mine.fail(.reading, .network("offline"))
    let first = await makeSync(store, mine).flush(server: "home")

    store = scratch.open()
    store.recordFinished(episode(4), at: now)
    let second = await makeSync(store, theirs).flush(server: "home")
    let foreign = await theirs.writes
    #expect(!first)
    #expect(second) // nothing of theirs is waiting
    #expect(foreign == [Write(item: "e4", played: true)])
    #expect(store.pending().map(\.ref.itemId) == ["e3"])

    await mine.recover()
    let third = await makeSync(store, mine).flush()
    let own = await mine.writes
    #expect(third)
    #expect(own == [Write(item: "e3", played: true)])
}

/// Plex may not say who signed in. A mark taken for that nobody would never be sent again.
@Test func aSignInWithoutAUserClaimsNoMarks() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let named = FakeServer("home", user: "me", episode(3), episode(4))
    let unnamed = FakeServer("home", user: "", episode(3), episode(4), episode(5))
    let store = scratch.open()
    store.recordFinished(episode(3), at: now)
    await named.fail(.reading, .network("offline"))
    _ = await makeSync(store, named).flush(server: "home")

    store.recordFinished(episode(5), at: now)
    let first = await makeSync(store, unnamed).flush(server: "home")
    let sent = await unnamed.writes
    #expect(first && sent == [Write(item: "e5", played: true)])

    store.recordFinished(episode(4), at: now)
    await unnamed.fail(.reading, .network("offline"))
    let second = await makeSync(store, unnamed).flush(server: "home")
    #expect(!second)
    await named.recover()
    let third = await makeSync(store, named).flush(server: "home")
    let rest = await named.writes
    #expect(third && rest == [Write(item: "e3", played: true), Write(item: "e4", played: true)])
}

private final class BusyServer: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var paths: [String] = []
    static func count(_ path: String) -> Int { lock.withLock { paths.filter { $0 == path }.count } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, let busy = HTTPURLResponse(url: url, statusCode: 503, httpVersion: nil, headerFields: nil)
        else { return }
        Self.lock.withLock { Self.paths.append(url.path) }
        client?.urlProtocol(self, didReceive: busy, cacheStoragePolicy: .notAllowed)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

/// Plex marks with a GET and counts every one as a play. The first may have worked although the answer was an error.
@Test func aRequestSentOnceIsNotRepeated() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [BusyServer.self]
    let session = URLSession(configuration: configuration)
    let mark = try #require(URL(string: "https://example.invalid/mark")), list = try #require(URL(string: "https://example.invalid/list"))
    _ = try? await HTTPTransport.send(URLRequest(url: mark), session: session, once: true)
    _ = try? await HTTPTransport.send(URLRequest(url: list), session: session)
    #expect(BusyServer.count("/mark") == 1)
    #expect(BusyServer.count("/list") == 2)
}

@Test func aMarkForAnItemThatIsGoneIsDropped() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(4))
    store.recordFinished(episode(3), at: now)
    store.recordFinished(episode(4), at: now)
    let done = await makeSync(store, server).flush(server: "home")
    let writes = await server.writes
    #expect(done)
    #expect(writes == [Write(item: "e4", played: true)])
    #expect(store.pending().isEmpty)
}

@Test(.timeLimit(.minutes(1)))
func aDeadServerDoesNotHoldUpAnother() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let dead = FakeServer("attic", episode(5, on: "attic")), alive = FakeServer("home", episode(3), episode(4))
    let sync = makeSync(store, dead, alive)
    store.recordFinished(episode(5, on: "attic"), at: now)
    store.recordFinished(episode(3), at: now)
    await dead.hang()
    let stuck = Task { await sync.flush(server: "attic") }
    let done = await sync.flush(server: "home")
    let writes = await alive.writes
    #expect(done)
    #expect(writes == [Write(item: "e3", played: true)])

    await dead.timeOut()
    let timedOut = await stuck.value
    store.recordFinished(episode(4), at: now)
    let everything = await sync.flush()
    let later = await alive.writes.count
    #expect(!timedOut)
    #expect(!everything)
    #expect(later == 2)
    #expect(store.pending().map(\.ref.serverId) == ["attic"])
}

@Test func aServerThatIsSignedOutKeepsItsMarks() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    store.recordFinished(episode(3), at: now)
    let done = await makeSync(store).flush()
    #expect(!done)
    #expect(store.pending().count == 1)
}

@Test func flushingTwiceAtOnceSendsOnce() async {
    let scratch = Scratch()
    defer { scratch.remove() }
    let store = scratch.open()
    let server = FakeServer("home", episode(3))
    let sync = makeSync(store, server)
    store.recordFinished(episode(3), at: now)
    async let one = sync.flush(server: "home")
    async let all = sync.flush()
    let results = await [one, all]
    let writes = await server.writes
    #expect(results == [true, true])
    #expect(writes.count == 1)
}
