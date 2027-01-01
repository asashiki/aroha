import Foundation
import os
import Testing
@testable import ArohaBangumi
@testable import ArohaCore
@testable import ArohaPlugins

/// Bangumi with subjects of three episodes each; the id of an episode is the subject's times 100 plus its number.
private final class FakeBangumi: URLProtocol, @unchecked Sendable {
    struct State {
        var collected: Set<Int> = [1, 2]
        var watched: Set<Int> = []
        /// Every change asked for, like "PUT 101" or "POST 1".
        var changes: [String] = []
        /// Refuses this many changes first.
        var refusals = 0
        /// Runs once, while it is being asked whether a subject is collected.
        var meanwhile: (@Sendable () -> Void)?
    }
    static let state = OSAllocatedUnfairLock(initialState: State())

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FakeBangumi.self]
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let (status, body) = Self.answer(request.httpMethod ?? "GET", request.url!)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }

    private static func answer(_ method: String, _ url: URL) -> (Int, [String: Any]) {
        let parts = url.path().split(separator: "/").map(String.init)
        if method != "GET" {
            let id = Int(parts.last!) ?? 0
            let status = state.withLock { state in
                state.changes.append("\(method) \(id)")
                if state.refusals > 0 {
                    state.refusals -= 1
                    return 503
                }
                if method == "POST" { state.collected.insert(id) } else { state.watched.insert(id) }
                return 204
            }
            return (status, [:])
        }
        // /v0/users/-/collections/<subject>/episodes
        if parts.last == "episodes", parts.count == 6, let subject = Int(parts[4]) {
            let now = state.withLock { $0 }
            guard now.collected.contains(subject) else { return (404, [:]) }
            return (200, ["total": 3, "data": episodes(subject).map { ["episode": $0, "type": now.watched.contains($0["id"]!) ? 2 : 0] as [String: Any] }])
        }
        // /v0/episodes?subject_id=<subject>
        if parts == ["v0", "episodes"] {
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let subject = query?.first { $0.name == "subject_id" }?.value.flatMap { Int($0) } ?? 0
            return (200, ["total": 3, "data": episodes(subject)])
        }
        // /v0/users/mira/collections/<subject>
        if parts.count == 5, parts[3] == "collections", let subject = Int(parts[4]) {
            let isCollected = state.withLock { $0.collected.contains(subject) }
            let meanwhile = state.withLock { state in
                defer { state.meanwhile = nil }
                return state.meanwhile
            }
            meanwhile?()
            return isCollected ? (200, ["type": 3]) : (404, [:])
        }
        return (200, ["total": 0, "data": [Any]()])
    }

    private static func episodes(_ subject: Int) -> [[String: Int]] {
        (1...3).map { ["id": subject * 100 + $0, "ep": $0, "sort": $0] }
    }
}

@Suite(.serialized) @MainActor struct BangumiMarksTests {
    private let works = WorkStore(fileURL: nil)
    private let ref = BangumiSeriesRef(serverId: LibraryIndex.accountPrefix + "1", seriesId: "show", series: "鬼灭之刃", season: 1)

    init() { FakeBangumi.state.withLock { $0 = .init() } }

    private var changes: [String] { FakeBangumi.state.withLock { $0.changes } }

    /// The store after a start, with episode 1 waiting in its file.
    private func start() throws -> BangumiStore {
        let mark = BangumiStore.PendingMark(ref: ref, episode: 1, added: Date(), attempts: 1, owner: "mira", watched: true)
        return try BangumiStore(works: works, web: FakeBangumi.session(), account: "mira", waiting: JSONEncoder().encode([mark]))
    }

    private func link(_ subject: Int, _ origin: LinkOrigin) { works.link(ref.place, subject: subject, origin: origin) }

    @Test func aWaitingMarkIsSent() async throws {
        link(1, .title)
        let store = try start()
        await store.flushPending()
        #expect(changes == ["PUT 101"])
        #expect(store.pending.isEmpty)
    }

    @Test func aMarkFromDiskIsDroppedOnceTheLinkIsUndone() async throws {
        link(1, .title)
        works.split(ref.place)
        let store = try start()
        await store.flushPending()
        #expect(changes.isEmpty)
        #expect(store.pending.isEmpty)
    }

    @Test func aMarkFromDiskFollowsACorrection() async throws {
        link(1, .title)
        link(2, .manual)
        let store = try start()
        await store.flushPending()
        #expect(changes == ["PUT 201"])
        #expect(store.pending.isEmpty)
    }

    @Test func aRetryFollowsACorrection() async throws {
        link(1, .title)
        FakeBangumi.state.withLock { $0.refusals = 1 }
        let store = try start()
        await store.flushPending()
        #expect(changes == ["PUT 101"])
        #expect(store.pending.count == 1)
        await store.correct(ref, to: BangumiSeriesInfo(subject: 2, title: "鬼灭之刃 游郭篇", eps: 3))
        #expect(changes == ["PUT 101", "PUT 201"])
        #expect(store.pending.isEmpty)
    }

    /// The link changes when all is read and only the change itself is left to send.
    @Test(arguments: [true, false]) func aCorrectionRightBeforeSendingCounts(isCollected: Bool) async throws {
        link(1, .title)
        let (works, place) = (works, ref.place)
        FakeBangumi.state.withLock {
            if !isCollected { $0.collected = [2] }
            $0.meanwhile = { works.link(place, subject: 2, origin: .manual) }
        }
        let store = try start()
        await store.flushPending()
        #expect(changes == ["PUT 201"])
        #expect(store.pending.isEmpty)
    }

    @Test func anUndoRightBeforeSendingCounts() async throws {
        link(1, .title)
        let (works, place) = (works, ref.place)
        FakeBangumi.state.withLock { $0.meanwhile = { works.split(place) } }
        let store = try start()
        await store.flushPending()
        #expect(changes.isEmpty)
        #expect(store.pending.isEmpty)
    }

    @Test func aShowIsCollectedFromItsPage() async throws {
        let store = try start(), before = store.detailRevision
        FakeBangumi.state.withLock { $0.refusals = 1 }
        #expect(await store.collect(3, as: .doing) != nil && store.detailRevision == before)
        #expect(await store.collect(3, as: .doing) == nil && store.detailRevision != before)
        #expect(changes == ["POST 3", "POST 3"] && FakeBangumi.state.withLock { $0.collected.contains(3) })
    }

    /// What a library left open must not stand in front of a server's copy, and the user's first server stays the first.
    @Test func anOpenLibraryCopyIsNotAskedForItsSeason() {
        let library = LibraryIndex.accountPrefix + "1"
        let open = BangumiLibraryIndex.Hit(serverId: library, series: "a", season: 1)
        let server = BangumiLibraryIndex.Hit(serverId: "emby", series: "b", season: 1)
        let linked = BangumiLibraryIndex.Hit(serverId: library, series: "c", season: 1, linked: true)
        #expect(BangumiLibraryIndex.certain([open, server, linked]) == [server, linked])
    }
}
