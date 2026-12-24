import Foundation
@testable import ArohaCore

/// A media server in memory with one series; its episodes are the silent `TestFilms`.
final class TestServer: MediaServerClient, @unchecked Sendable {
    let account = ServerAccount(id: "test", kind: .emby, name: "test", url: "http://test.invalid", userId: "u", userName: nil, tokenRef: nil)
    let shelf: [MediaItem]
    private let lock = NSLock()
    private var slow = false

    /// While true, nobody hears where an episode is.
    var isSlow: Bool {
        get { lock.withLock { slow } }
        set { lock.withLock { slow = newValue } }
    }

    /// `runtime`: what the server says an episode lasts; it says nothing by default.
    init(episodes: Int, runtime: Double? = nil) {
        shelf = (1...episodes).map { number in
            var item = MediaItem(ref: ItemRef(serverId: "test", itemId: "e\(number)"), kind: .episode, title: "E\(number)")
            item.seriesId = "s"
            item.seriesTitle = "Show"
            item.parentIndex = 1
            item.index = number
            item.runtime = runtime
            return item
        }
    }

    func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource {
        while isSlow { try await Task.sleep(for: .milliseconds(10)) }
        return PlaybackSource(item: item, url: await TestFilms.file(item.index ?? 1))
    }

    func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem] { shelf }
    func item(_ id: String) async throws -> MediaItem {
        guard let item = shelf.first(where: { $0.ref.itemId == id }) else { throw no }
        return item
    }

    private var no: MediaServerError { .unsupported("test") }
    func search(_ term: String, limit: Int) async throws -> [MediaItem] { [] }
    func items(_ query: ItemQuery) async throws -> ItemPage { throw no }
    func libraries() async throws -> [Library] { throw no }
    func homeSections() async throws -> [HomeSection] { throw no }
    func children(of id: String) async throws -> [MediaItem] { throw no }
    func seasons(seriesId: String) async throws -> [MediaItem] { throw no }
    func nextUp(seriesId: String?) async throws -> [MediaItem] { throw no }
    func similar(to id: String) async throws -> [MediaItem] { throw no }
    func genres(parentId: String?) async throws -> [String] { throw no }
    func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL? { nil }
    func personImageURL(_ person: Person, maxWidth: Int?) -> URL? { nil }
    func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async {}
    func setPlayed(_ itemId: String, _ played: Bool) async throws {}
    func setFavorite(_ itemId: String, _ favorite: Bool) async throws {}
}
