import Foundation
import Observation
import ArohaCore

public extension Notification.Name {
    /// Posted on the main actor after a playback session stops (and its `.stopped` server report finishes),
    /// so views such as HomeView can refresh Continue Watching immediately.
    static let arohaPlaybackDidStop = Notification.Name("aroha.playbackDidStop")
}

/// Writes to one server, strictly in order: `.stopped` never races with an in-flight `.progress`, nor a mark made right
/// afterwards with either.
@MainActor
private final class ServerQueue {
    private struct Entry { let isProgress: Bool; let work: @Sendable () async -> Void }
    private var waiting: [Entry] = []
    private var isRunning = false
    private var watchers: [CheckedContinuation<Void, Never>] = []

    /// A progress report still waiting is worth nothing once there is a newer one. Everything else keeps its turn.
    func enqueue(isProgress: Bool = false, _ work: @escaping @Sendable () async -> Void) {
        if isProgress { waiting.removeAll(where: \.isProgress) }
        waiting.append(Entry(isProgress: isProgress, work: work))
        guard !isRunning else { return }
        isRunning = true
        Task(priority: .utility) { await run() }
    }

    private func run() async {
        while !waiting.isEmpty { await waiting.removeFirst().work() }
        isRunning = false
        for watcher in watchers { watcher.resume() }
        watchers = []
    }

    func finished() async {
        if isRunning { await withCheckedContinuation { watchers.append($0) } }
    }
}

/// CONTRACT: how the UI starts playback. Resolves the server's `PlaybackSource`, applies resume, builds the
/// `PlaybackRequest`, loads it into `PlayerModel.shared`, reports progress to the server, records progress and what was
/// watched in `WorkStore`, and queues the next episode.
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
    public var isResolving: Bool { isStarting || awaitsCommand }
    /// The same for what the viewer or a room opens.
    private var isStarting = false
    /// The app was started to play one thing: until that is on its way, the window shows no page.
    public var opensDirectly = false

    public var hasNext: Bool { queueIndex.map { $0 + 1 < queue.count } ?? false }
    public var hasPrevious: Bool { queueIndex.map { $0 > 0 } ?? false }
    public var nextItem: MediaItem? { queueIndex.flatMap { $0 + 1 < queue.count ? queue[$0 + 1] : nil } }

    @ObservationIgnored private var source: PlaybackSource?
    /// The source that met the watch rule in this playback.
    @ObservationIgnored private var watched: PlaybackSource?
    /// The address loaded last, of a source that isn't a server.
    @ObservationIgnored private var opened: URL?
    @ObservationIgnored private var lastProgressReport = Date.distantPast
    @ObservationIgnored private var observer: UUID?
    @ObservationIgnored private var queueIsExplicit = false
    @ObservationIgnored private var startToken = 0
    /// The same for what a room asked for. Apart, so that it does not cancel what the viewer has just picked.
    @ObservationIgnored private var roomToken = 0
    /// And for commands: until its film loads, a command stands in nobody's way.
    @ObservationIgnored private var commandToken = 0
    /// `startToken` when the command still being resolved began. It is off once that has moved on.
    private var commandStart: Int?
    private var awaitsCommand: Bool { commandStart == startToken }
    @ObservationIgnored private var commandWaiters: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var servers: [String: ServerQueue] = [:]

    /// For checks: servers and records that are not the user's.
    struct StandIn {
        var client: any MediaServerClient
        var works: WorkStore
    }
    @ObservationIgnored var standIn: StandIn? { didSet { (queue, queueIndex) = ([], nil) } }
    private var works: WorkStore { standIn?.works ?? .shared }
    private func signedIn(_ server: String) -> (any MediaServerClient)? {
        if let standIn { standIn.client } else { ServerManager.shared.client(server) }
    }

    public init() {}

    /// Closing the player cancels a pending auto-advance even while the server is resolving its URL. `keepingRoom`: what
    /// was closed is private, and the room's episode still opens.
    func cancelPendingStart(keepingRoom: Bool = false) {
        startToken += 1
        if !keepingRoom { roomToken += 1 }
        isStarting = false
    }

    /// One server that doesn't answer holds up only its own writes.
    private func queue(for server: String) -> ServerQueue {
        if let known = servers[server] { return known }
        let new = ServerQueue()
        servers[server] = new
        return new
    }

    /// Waits for all queued server writes (including `.stopped`), for `timeout` at most. What is still under way then is
    /// left to itself; marks are saved before they are sent.
    public func flushReports(timeout: Duration = .seconds(2)) async {
        let (over, end) = AsyncStream.makeStream(of: Void.self)
        let queues = Array(servers.values)
        Task {
            for queue in queues { await queue.finished() }
            end.finish()
        }
        let limit = Task {
            try? await Task.sleep(for: timeout)
            end.finish()
        }
        for await _ in over {}
        limit.cancel()
    }

    /// Sends what was marked by hand, behind every report already queued for that server: a stopped report arriving
    /// later would mark an episode again that was just unmarked. nil: every signed-in server. false: something is still
    /// waiting.
    @discardableResult
    public func syncWatched(server: String? = nil) async -> Bool {
        guard let server else {
            let runs = ServerManager.shared.accounts.map { account in Task { await syncWatched(server: account.id) } }
            var done = true
            for run in runs where await !run.value { done = false }
            return done
        }
        return await withCheckedContinuation { result in
            queue(for: server).enqueue { result.resume(returning: await WatchSync.shared.flush(server: server)) }
        }
    }

    /// Play a server item. `resume`: nil = follow the user's setting, true/false = force. `position` overrides both.
    /// In a room this and every other way of opening something is for everyone, see `open`.
    public func play(_ item: MediaItem, resume: Bool? = nil, at position: Double? = nil) async throws {
        try await play(item, resume: resume, position: position, as: nil)
    }

    /// What became of a wish to play something.
    enum Opening: Equatable {
        /// Something else was picked meanwhile, or it isn't wanted any more.
        case superseded
        /// It loads in this player, as the load with this token.
        case here(Int)
        /// The room has been told and decides.
        case room
    }

    /// Plays this copy as the episode the room asked for. False when something else was opened meanwhile.
    func play(_ item: MediaItem, as media: WatchMedia) async throws -> Bool {
        try await play(item, resume: false, position: 0, as: media) != .superseded
    }

    /// As `play`, for a command: says what became of it. `stillWanted` is asked again when the server has answered. Until
    /// it loads, the queue stays that of the film that is playing.
    func open(_ item: MediaItem, at position: Double?, if stillWanted: @escaping @MainActor () -> Bool) async throws -> Opening {
        try await play(item, resume: nil, position: position, as: nil, isCommand: true, if: stillWanted)
    }

    @discardableResult
    private func play(_ item: MediaItem, resume: Bool?, position: Double?, as media: WatchMedia?, isCommand: Bool = false,
                      if stillWanted: @escaping @MainActor () -> Bool = { true }) async throws -> Opening {
        try await start(item, resume: resume, position: position, as: media, findsEpisodes: item.kind == .episode, isCommand: isCommand,
                        if: stillWanted) { [self] in
            let index = queue.firstIndex { $0.id == item.id }
            // The room moving through a list the viewer started leaves it that list.
            if media == nil || index == nil { queueIsExplicit = false }
            if index == nil { queue = [item] }
            queueIndex = index ?? 0
        }
    }

    /// Play a local file (drag-and-drop / Open…).
    public func playFile(_ url: URL) { playFile(url, as: nil) }

    /// `media`: what the room calls the episode this file was picked for.
    func playFile(_ url: URL, as media: WatchMedia?) {
        cancelPendingStart()
        open(.file(url, of: nil), RoomPlayer.concerns(url), at: 0, as: media, describe: { $0.describeFile(url) }) { [self] position, paused in
            takeOver(queue: [])
            var request = PlaybackRequest(url: url, title: url.deletingPathExtension().lastPathComponent)
            #if os(macOS)
            // On a phone the folder can be one of the system's, with a name nobody knows.
            request.subtitle = url.deletingLastPathComponent().lastPathComponent
            #endif
            request.startPosition = position
            PlayerModel.shared._load(request, paused: paused)
        }
    }

    /// Play the finished download of a server item. Works without the server; its state is as old as the download, so
    /// it is not taken for news.
    public func playFile(_ url: URL, of item: MediaItem) { playFile(url, of: item, as: nil) }

    func playFile(_ url: URL, of item: MediaItem, as media: WatchMedia?) {
        cancelPendingStart()
        open(.file(url, of: item), RoomPlayer.concerns(item), at: resumePosition(item, resume: nil), as: media,
             describe: { $0.describe(item) }) { [self] position, paused in
            takeOver(queue: [item])
            var source = PlaybackSource(item: item, url: url)
            source.duration = item.runtime
            self.source = source
            current = item
            // Its started report still reaches the server, which may clear the played flag there.
            works.recordStarted(item, isFresh: false)
            PlayerModel.shared._load(Self.request(for: source, startAt: position), paused: paused)
        }
    }

    /// The one way to the player. Alone it loads right away. In a room the viewer's choice is told to everyone, and loads
    /// when the room asks for it; `media` is set when the room has asked already. Superseded when that is over.
    @discardableResult
    private func open(_ copy: RoomPlayer.Copy, _ concernsRoom: Bool, at position: Double, as media: WatchMedia?,
                      describe: (RoomPlayer) -> WatchMedia, _ load: @escaping RoomPlayer.Load) -> Opening {
        let model = PlayerModel.shared
        guard let room = model.room, concernsRoom else {
            guard media == nil else { return .superseded }
            model.room?.turnedAway()
            load(position, false)
            return .here(model.session.loadToken)
        }
        if let media { return room.answer(media, copy, load) ? .here(model.session.loadToken) : .superseded }
        room.choose(describe(room), copy, at: position, load)
        return room.party == nil ? .here(model.session.loadToken) : .room
    }

    /// Drops whatever was playing or still being resolved.
    private func takeOver(queue items: [MediaItem]) {
        installObserver()
        cancelPendingStart()
        queue = items
        queueIndex = items.isEmpty ? nil : 0
        queueIsExplicit = false
        current = nil
        source = nil
        lastProgressReport = .distantPast
    }

    /// Play a list in order (album, playlist, season) starting at `index`.
    public func play(queue items: [MediaItem], startAt index: Int) async throws {
        guard items.indices.contains(index) else { return }
        try await start(items[index], resume: nil) { [self] in
            queue = items
            queueIndex = index
            queueIsExplicit = true
        }
    }

    /// Jump to `index` of the current queue (queue lists, Now Playing).
    public func jump(to index: Int) async throws { try await jump(to: index, if: { true }) }

    @discardableResult
    private func jump(to index: Int, isCommand: Bool = false, if stillWanted: @escaping @MainActor () -> Bool) async throws -> Opening {
        guard queue.indices.contains(index) else { return .superseded }
        // In a room from the start: everyone has another place to resume at.
        return try await start(queue[index], resume: nil, position: PlayerModel.shared.steering == nil ? nil : 0, targetIndex: index,
                        isCommand: isCommand, if: stillWanted) {}
    }

    public func next() async throws { try await next(if: { true }) }

    /// `stillWanted` is asked again when the server has answered: the automatic next opens nothing that is off by then.
    private func next(if stillWanted: @escaping @MainActor () -> Bool) async throws {
        guard let i = queueIndex, i + 1 < queue.count else { return }
        try await jump(to: i + 1, if: stillWanted)
    }

    public func previous() async throws {
        guard let i = queueIndex, i > 0 else { return }
        try await jump(to: i - 1)
    }

    /// For a command: the next (1) or the previous (-1) of the queue, and what became of it.
    func step(_ offset: Int) async throws -> Opening {
        guard let i = queueIndex else { return .superseded }
        return try await jump(to: i + offset, isCommand: true, if: { true })
    }

    // MARK: Internals

    /// `arrange` puts the item into the queue: at once, but in a room only when it loads, because the room can decide
    /// otherwise until then, and so for a command, which can fail without the viewer having touched anything.
    /// `findsEpisodes`: the queue becomes the series.
    @discardableResult
    private func start(_ item: MediaItem, resume: Bool?, position: Double? = nil, targetIndex: Int? = nil,
                       as media: WatchMedia? = nil, findsEpisodes: Bool = false, isCommand: Bool = false,
                       if stillWanted: @escaping @MainActor () -> Bool = { true },
                       arrange: @escaping @MainActor () -> Void) async throws -> Opening {
        installObserver()
        let arrangesLate = isCommand || PlayerModel.shared.room != nil
        if !arrangesLate { arrange() }
        guard let client = signedIn(item.ref.serverId) else { throw MediaServerError.notSignedIn }
        let token: ReferenceWritableKeyPath<PlaybackLauncher, Int> = isCommand ? \.commandToken : media == nil ? \.startToken : \.roomToken
        self[keyPath: token] += 1
        let mine = self[keyPath: token], viewers = startToken
        if isCommand { commandStart = viewers } else { isStarting = true }
        defer { if self[keyPath: token] == mine { if isCommand { commandIsOver() } else { isStarting = false } } }
        let source = try await client.playbackSource(for: item, startPosition: position ?? resumePosition(item, resume: resume),
                                                     audioStream: nil, subtitleStream: nil)
        guard self[keyPath: token] == mine, !isCommand || startToken == viewers, stillWanted() else { return .superseded }
        if isCommand {
            // Not for a step through the queue: where that begins is nobody's wish.
            if targetIndex == nil, let position, RoomPlayer.concerns(item), let room = PlayerModel.shared.room {
                try room.move(to: position, within: room.describe(item))
            }
            // From here on it counts like a choice of the viewer.
            cancelPendingStart(keepingRoom: true)
        }
        // The source carries the server's newest position; the list the item came from can be old.
        let startAt = position ?? resumePosition(source.item, resume: resume)
        return open(.item(item), RoomPlayer.concerns(item), at: startAt, as: media, describe: { $0.describe(item) }) { [self] position, paused in
            if arrangesLate { arrange() }
            // A failed "next" must not advance the cursor and skip an episode on retry.
            if let targetIndex { queueIndex = targetIndex }
            self.source = source
            current = item
            lastProgressReport = .distantPast
            if findsEpisodes { Task { await loadEpisodes(around: item) } }
            // Before the first report: some servers clear their played flag when playback starts.
            works.recordStarted(source.item)
            // The room may be further than this copy goes, and starting at its very end would count as having seen it.
            let end = paused ? source.duration ?? item.runtime ?? 0 : 0
            PlayerModel.shared._load(Self.request(for: source, startAt: end > 1 ? min(position, end - 1) : position), paused: paused)
        }
    }

    private func commandIsOver() {
        commandStart = nil
        let waiters = commandWaiters
        commandWaiters = []
        waiters.forEach { $0.resume() }
    }

    private func noCommand() async {
        while awaitsCommand { await withCheckedContinuation { commandWaiters.append($0) } }
    }

    /// The newer of the server's and this Mac's positions; 0 starts over.
    private func resumePosition(_ item: MediaItem, resume: Bool?) -> Double {
        guard resume ?? (Settings.string(.resumeBehaviour, default: "ask") != "start") else { return 0 }
        let state = works.state(of: item, server: item.user)
        // Watched, or in the last 5%: start over.
        if let runtime = item.runtime, runtime > 0,
           state.position >= runtime * (state.played ? WatchGate.fraction : 0.95) { return 0 }
        return max(0, state.position)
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
        request.login = source.login
        request.startPosition = startAt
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
              let client = signedIn(item.ref.serverId),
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
        PlayerModel.shared.addRequestRewriter { [weak self] request in await self?.renewed(request) }
    }

    /// A network drive's link runs out, and a share may have been unmounted. Loading the same address again, as 重试 does,
    /// asks the library first. Not for a copy that another module has put in its place, nor for a file that is there, as a
    /// download is.
    func renewed(_ request: PlaybackRequest) async -> PlaybackRequest? {
        guard let old = request.source, !old.item.ref.isOnServer, request.url == old.url else { return nil }
        guard opened == request.url else {
            opened = request.url
            return nil
        }
        let url = request.url
        // Off the main thread: a share that hangs answers late.
        if url.isFileURL, await Task.detached(operation: { FileManager.default.isReadableFile(atPath: url.path) }).value { return nil }
        guard let fresh = try? await signedIn(old.item.ref.serverId)?.playbackSource(for: old.item, startPosition: request.startPosition,
                                                                                  audioStream: nil, subtitleStream: nil) else { return nil }
        opened = fresh.url
        // Nothing new: whatever else has something to say about this film may.
        guard fresh.url != request.url || fresh.headers != request.headers || fresh.login != request.login else { return nil }
        var source = old, request = request
        (source.url, source.headers, source.login) = (fresh.url, fresh.headers, fresh.login)
        (request.url, request.headers, request.login, request.source) = (fresh.url, fresh.headers, fresh.login, source)
        // Still the same playback, for the reports and for what follows it.
        if self.source == old { self.source = source }
        if watched == old { watched = source }
        return request
    }

    private func handle(_ event: PlaybackEvent) {
        let model = PlayerModel.shared
        switch event {
        case .started(let request, _):
            watched = nil
            report(.started, request: request, position: model.position, paused: model.isPaused)
        case .nearlyFinished(let request):
            guard let source = request.source else { return }
            watched = source
            works.recordFinished(source.item)
        case .paused(let paused):
            // Reaching the end also pauses the file, after its stopped report. Nothing may follow that one.
            if let request = model.request, model.phase != .ended {
                report(paused ? .paused : .progress, request: request, position: model.position, paused: paused)
            }
        case .seeked(let position):
            if let request = model.request, model.phase != .ended {
                report(.progress, request: request, position: position, paused: model.isPaused)
            }
        case .tick(let position, _):
            if Date().timeIntervalSince(lastProgressReport) >= 10, let request = model.request {
                report(.progress, request: request, position: position, paused: false)
            }
        case .ended(let request, let position, let completed):
            reportStopped(request: request, position: position, completed: completed)
            guard completed, let source = request.source, source == self.source else { return }
            // Watching something else than the room: that must not pull everyone along when it ends.
            let mayFollow = { model.room?.followsOn != false || !RoomPlayer.concerns(source.item) }
            guard mayFollow() else { return }
            let item = source.item
            let autoplay = item.kind == .track || (queueIsExplicit && item.kind != .episode)
                || Settings.bool(.autoPlayNext, default: true)
            if autoplay, hasNext, !isStarting {
                let token = startToken
                let advance: () -> Void = {
                    Task { @MainActor in
                        // Asked again when the server has answered. Not the token: `next` raises it itself.
                        let stillWanted: @MainActor () -> Bool = {
                            model.phase == .ended && model.request == request && mayFollow()
                                && (model.steering == nil || model.room?.isOver != false)
                        }
                        guard token == self.startToken, stillWanted() else { return }
                        // A command goes first. When nothing comes of it, this follows after all.
                        await self.noCommand()
                        guard token == self.startToken, stillWanted() else { return }
                        do { try await self.next(if: stillWanted) } catch {
                            guard model.request == request, model.phase == .ended, !self.isResolving else { return }
                            model.osdMessage = "下一集播放失败：\(error.localizedDescription)"
                        }
                    }
                }
                let follow = {
                    if item.kind == .episode { model.scheduleNext(self.nextItem?.episodeLabel, advance: advance) } else { advance() }
                }
                if model.steering != nil, let room = model.room { room.whenOver(follow) } else { follow() }
            }
        default:
            break
        }
    }

    private func report(_ kind: PlaybackReport, request: PlaybackRequest, position: Double, paused: Bool) {
        guard let source = request.source else { return }
        lastProgressReport = Date()
        let position = record(position, of: source)
        guard let client = signedIn(source.item.ref.serverId) else { return }
        queue(for: source.item.ref.serverId).enqueue(isProgress: kind == .progress) {
            await client.report(kind, source: source, position: position, paused: paused)
        }
    }

    /// Keeps the position on this Mac, reachable server or not. Returns the one the server may be told: servers mark an
    /// item played by position alone, so they don't hear of the last tenth until the watch rule is met.
    private func record(_ position: Double, of source: PlaybackSource) -> Double {
        let item = source.item
        guard WorkQuery(item) != nil else { return position }
        let played = PlayerModel.shared.duration
        let runtime = [source.duration, item.runtime].compactMap { $0 }.first { $0 > 0 } ?? played
        works.recordProgress(item, position: position, duration: played > 0 ? played : runtime)
        return WatchGate.reportable(position, duration: runtime, passed: source == watched)
    }

    private func reportStopped(request: PlaybackRequest, position: Double, completed: Bool) {
        guard let source = request.source else {
            NotificationCenter.default.post(name: .arohaPlaybackDidStop, object: nil)
            return
        }
        lastProgressReport = Date()
        let item = source.item
        let position = record(position, of: source)
        // Playing again from the end has to meet the rule again.
        watched = nil
        // Music has no watch rule: a track played to its end counts.
        let trackPlayed = completed && source == self.source && item.kind != .liveChannel && WorkQuery(item) == nil
        let client = signedIn(item.ref.serverId), isReal = standIn == nil
        queue(for: item.ref.serverId).enqueue {
            if let client {
                await client.report(.stopped, source: source, position: position, paused: true)
                if trackPlayed { try? await client.setPlayed(item.ref.itemId, true) }
            }
            // The stopped report may have marked the item already, so this comes after it.
            if isReal { await WatchSync.shared.flush(server: item.ref.serverId) }
            await MainActor.run {
                NotificationCenter.default.post(name: .arohaPlaybackDidStop, object: nil)
            }
        }
    }
}

public extension MediaItem {
    /// Play picks up from a saved position, as `PlaybackLauncher` does. Ask an item whose `user` is the merged state,
    /// `WorkStore.state(of:server:)`.
    var resumes: Bool {
        guard let progress else { return false }
        return progress < (user.played ? WatchGate.fraction : 0.95)
    }
}

/// `EpisodeContinuation` is done with whatever was watched. Ask this first.
public enum Rewatch {
    /// The episode played last, when it was already watched and stopped partway. One left like that earlier does not
    /// come back once another was played. `episodes` carry the merged state.
    public static func current(in episodes: [MediaItem]) -> MediaItem? {
        guard let last = episodes.max(by: {
            ($0.user.lastPlayed ?? .distantPast) < ($1.user.lastPlayed ?? .distantPast)
        }), last.user.played, last.resumes else { return nil }
        return last
    }
}

/// Resolve a library's series-wide Next Up hint against the episodes actually on screen.
/// A tracker's watched count is not an episode number or a playback position.
public enum EpisodeContinuation {
    public static func canResume(_ item: MediaItem) -> Bool {
        !item.user.played && item.user.position > 0 && (item.progress ?? 0) < 0.95
    }

    public static func next(in episodes: [MediaItem], suggested: MediaItem?) -> MediaItem? {
        if let resume = episodes.filter(canResume).max(by: {
            ($0.user.lastPlayed ?? .distantPast) < ($1.user.lastPlayed ?? .distantPast)
        }) {
            return resume
        }
        if let suggested, let local = episodes.first(where: { $0.ref == suggested.ref }), !local.user.played {
            return local
        }
        return episodes.first { !$0.user.played }
    }
}
