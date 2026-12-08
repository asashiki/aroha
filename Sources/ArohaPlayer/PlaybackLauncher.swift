import Foundation
import Observation
import ArohaCore

/// CONTRACT: how the UI starts playback. Resolves the server's `PlaybackSource`, applies resume, builds the
/// `PlaybackRequest`, loads it into `PlayerModel.shared`, reports progress to the server, marks played, and queues the
/// next episode.
@MainActor @Observable
public final class PlaybackLauncher {
    public static let shared = PlaybackLauncher()

    /// What plays in order: an album / playlist / season, or the series' episodes around the one playing.
    public private(set) var queue: [MediaItem] = []
    /// Index of the playing item in `queue`; nil when the queue doesn't hold it (local file, lone movie).
    public private(set) var queueIndex: Int?
    /// The server item playing now.
    public private(set) var current: MediaItem?
    /// Resolving the source of the next item.
    public private(set) var isResolving = false

    public var hasNext: Bool { queueIndex.map { $0 + 1 < queue.count } ?? false }
    public var hasPrevious: Bool { queueIndex.map { $0 > 0 } ?? false }
    public var nextItem: MediaItem? { queueIndex.flatMap { $0 + 1 < queue.count ? queue[$0 + 1] : nil } }

    @ObservationIgnored private var source: PlaybackSource?
    @ObservationIgnored private var lastProgressReport = Date.distantPast
    @ObservationIgnored private var observer: UUID?
    @ObservationIgnored private var queueIsExplicit = false

    public init() {}

    /// Play a server item. `resume`: nil = follow the user's setting, true/false = force.
    public func play(_ item: MediaItem, resume: Bool? = nil) async throws {
        queueIsExplicit = false
        if !queue.contains(where: { $0.id == item.id }) { queue = [item]; queueIndex = 0 } else {
            queueIndex = queue.firstIndex { $0.id == item.id }
        }
        try await start(item, resume: resume)
        if item.kind == .episode { Task { await self.loadEpisodes(around: item) } }
    }

    /// Play a local file (drag-and-drop / Open…).
    public func playFile(_ url: URL) {
        installObserver()
        queue = []
        queueIndex = nil
        current = nil
        source = nil
        var request = PlaybackRequest(url: url, title: url.deletingPathExtension().lastPathComponent)
        request.subtitle = url.deletingLastPathComponent().lastPathComponent
        PlayerModel.shared.load(request)
    }

    /// Play a list in order (album, playlist, season) starting at `index`.
    public func play(queue items: [MediaItem], startAt index: Int) async throws {
        guard items.indices.contains(index) else { return }
        queue = items
        queueIndex = index
        queueIsExplicit = true
        try await start(items[index], resume: items.count > 1 ? false : nil)
    }

    /// Jump to `index` of the current queue (queue lists, Now Playing).
    public func jump(to index: Int) async throws {
        guard queue.indices.contains(index) else { return }
        queueIndex = index
        try await start(queue[index], resume: false)
    }

    public func next() async throws {
        guard let i = queueIndex, i + 1 < queue.count else { return }
        queueIndex = i + 1
        try await start(queue[i + 1], resume: false)
    }

    public func previous() async throws {
        guard let i = queueIndex, i > 0 else { return }
        queueIndex = i - 1
        try await start(queue[i - 1], resume: false)
    }

    // MARK: Internals

    private func start(_ item: MediaItem, resume: Bool?) async throws {
        installObserver()
        guard let client = ServerManager.shared.client(item.ref.serverId) else { throw MediaServerError.notSignedIn }
        isResolving = true
        defer { isResolving = false }
        let startAt = resumePosition(item, resume: resume)
        let source = try await client.playbackSource(for: item, startPosition: startAt > 0 ? startAt : nil,
                                                     audioStream: nil, subtitleStream: nil)
        self.source = source
        current = item
        lastProgressReport = .distantPast
        PlayerModel.shared.load(Self.request(for: source, startAt: startAt))
    }

    private func resumePosition(_ item: MediaItem, resume: Bool?) -> Double {
        let position = item.user.position
        guard position > 0 else { return 0 }
        // A position in the last 5% counts as watched: start over.
        if let runtime = item.runtime, runtime > 0, position >= runtime * 0.95 { return 0 }
        let wanted = resume ?? (Settings.string(.resumeBehaviour, default: "ask") != "start")
        return wanted ? position : 0
    }

    static func request(for source: PlaybackSource, startAt: Double) -> PlaybackRequest {
        let item = source.item
        var title = item.title
        var subtitle: String?
        switch item.kind {
        case .episode:
            title = item.seriesTitle ?? item.title
            subtitle = [item.episodeLabel, item.seriesTitle != nil ? item.title : nil].compactMap { $0 }.joined(separator: " · ")
        case .track:
            subtitle = [item.artists.joined(separator: ", "), item.album].compactMap { $0?.isEmpty == false ? $0 : nil }
                .joined(separator: " · ")
        default:
            subtitle = item.year.map(String.init)
        }
        var request = PlaybackRequest(url: source.url, title: title)
        request.subtitle = subtitle?.isEmpty == false ? subtitle : nil
        request.headers = source.headers
        request.startPosition = source.startPosition > 0 ? source.startPosition : startAt
        request.chapters = source.chapters
        request.markers = source.markers
        request.source = source
        request.externalSubtitles = source.streams.compactMap { stream in
            guard stream.kind == .subtitle, stream.isExternal, let url = stream.deliveryURL else { return nil }
            return ExternalTrack(kind: .subtitle, url: url, title: stream.displayTitle, language: stream.language,
                                 select: false)
        }
        return request
    }

    /// The series' episodes (specials only around a special), so "next" can follow.
    private func loadEpisodes(around item: MediaItem) async {
        guard !queueIsExplicit, let seriesId = item.seriesId,
              let client = ServerManager.shared.client(item.ref.serverId),
              var episodes = try? await client.episodes(seriesId: seriesId, seasonId: nil), !episodes.isEmpty else { return }
        let special = (item.parentIndex ?? 1) == 0
        episodes = episodes.filter { ((($0.parentIndex ?? 1) == 0) == special) || $0.id == item.id }
        guard current?.id == item.id, let index = episodes.firstIndex(where: { $0.id == item.id }) else { return }
        queue = episodes
        queueIndex = index
    }

    private func installObserver() {
        guard observer == nil else { return }
        observer = PlayerModel.shared.addObserver { [weak self] event in self?.handle(event) }
    }

    private func handle(_ event: PlaybackEvent) {
        let model = PlayerModel.shared
        switch event {
        case .started(let request, _):
            report(.started, request: request, position: model.position, paused: model.isPaused)
        case .paused(let paused):
            if let request = model.request { report(paused ? .paused : .progress, request: request, position: model.position, paused: paused) }
        case .seeked(let position):
            if let request = model.request { report(.progress, request: request, position: position, paused: model.isPaused) }
        case .tick(let position, _):
            if Date().timeIntervalSince(lastProgressReport) >= 10, let request = model.request {
                report(.progress, request: request, position: position, paused: false)
            }
        case .ended(let request, let position, let completed):
            report(.stopped, request: request, position: position, paused: true)
            guard completed, let source = request.source, source == self.source else { return }
            let item = source.item
            if let client = ServerManager.shared.client(item.ref.serverId), item.kind != .liveChannel {
                Task { try? await client.setPlayed(item.ref.itemId, true) }
            }
            let autoplay = item.kind == .track || queueIsExplicit || Settings.bool(.autoPlayNext, default: true)
            if autoplay, hasNext {
                Task { @MainActor in
                    do { try await self.next() } catch { model.osdMessage = "下一集播放失败：\(error.localizedDescription)" }
                }
            }
        default:
            break
        }
    }

    private func report(_ kind: PlaybackReport, request: PlaybackRequest, position: Double, paused: Bool) {
        guard let source = request.source, let client = ServerManager.shared.client(source.item.ref.serverId) else { return }
        lastProgressReport = Date()
        Task.detached { await client.report(kind, source: source, position: position, paused: paused) }
    }
}
