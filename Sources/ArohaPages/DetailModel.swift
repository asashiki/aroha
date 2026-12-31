import SwiftUI
import Observation
import ArohaCore
import ArohaPlayer

@MainActor @Observable
public final class DetailModel {
    public private(set) var item: MediaItem
    public private(set) var loadingItem = true
    public private(set) var error: String?

    // Series / season / episode
    public private(set) var seasons: [MediaItem] = []
    public var seasonId: String?
    public private(set) var episodes: [MediaItem] = []
    public private(set) var loadingEpisodes = false
    public private(set) var episodesError: String?
    private var suggested: MediaItem?
    public var selectedSeason: MediaItem? { seasons.first { $0.ref.itemId == seasonId } }
    public var nextUp: MediaItem? {
        let shown = episodes.map(\.current)
        guard let next = Rewatch.current(in: shown) ?? EpisodeContinuation.next(in: shown, suggested: suggested)
        else { return nil }
        return episodes.first { $0.ref == next.ref }
    }

    // Containers (collections, folders, playlists)
    public private(set) var children: [MediaItem] = []
    public private(set) var loadingChildren = false
    public private(set) var similar: [MediaItem] = []

    @ObservationIgnored private var episodesTask: Task<Void, Never>?
    @ObservationIgnored private var loadGeneration = 0
    @ObservationIgnored private var episodeGeneration = 0

    public init(item: MediaItem) {
        self.item = item
    }

    public static func key(_ ref: ItemRef) -> String { "\(ref.serverId)/item/\(ref.itemId)" }

    public var client: (any MediaServerClient)? { ServerManager.shared.client(item.ref.serverId) }

    /// Series id the episode list belongs to.
    public var seriesId: String? {
        switch item.kind {
        case .series: item.ref.itemId
        case .season: item.seriesId ?? item.parentId
        case .episode: item.seriesId
        default: nil
        }
    }
    public var hasEpisodes: Bool { seriesId != nil }

    public func load() async {
        guard let client else { error = "服务器未登录"; loadingItem = false; return }
        loadGeneration &+= 1
        let generation = loadGeneration
        let ref = item.ref
        if loadingItem, let cached = await MediaCache.shared.valueAsync(MediaItem.self, key: Self.key(ref)) {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            item = cached
            loadingItem = false
        }
        async let similarTask: [MediaItem] = (try? await client.similar(to: ref.itemId)) ?? []
        do {
            let settled = UserStateOverrides.shared.settled()
            let fresh = try await client.item(ref.itemId)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            item = fresh
            error = nil
            MediaCache.shared.store(fresh, key: Self.key(ref))
            WorkStore.shared.noteServerState([fresh])
            UserStateOverrides.shared.serverAnswered([fresh], settled: settled)
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        loadingItem = false
        if hasEpisodes {
            await loadSeasons()
        } else if item.kind.isContainer {
            loadingChildren = true
            let settled = UserStateOverrides.shared.settled()
            children = (try? await client.children(of: ref.itemId)) ?? []
            WorkStore.shared.noteServerState(children)
            UserStateOverrides.shared.serverAnswered(children, settled: settled)
            loadingChildren = false
        }
        similar = await similarTask
    }

    public func selectSeason(_ id: String) {
        guard seasonId != id else { return }
        seasonId = id
        episodes = []
        episodesError = nil
        loadingEpisodes = true
        episodesTask?.cancel()
        episodesTask = Task { [weak self] in
            await self?.loadEpisodes()
        }
    }

    public func loadSeasons() async {
        guard let client, let seriesId else { return }
        let generation = loadGeneration
        let key = "\(item.ref.serverId)/seasons/\(seriesId)"
        if seasons.isEmpty, let cached = await MediaCache.shared.valueAsync([MediaItem].self, key: key) {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            seasons = cached
        }
        do {
            let settled = UserStateOverrides.shared.settled()
            let list = try await client.seasons(seriesId: seriesId)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            seasons = list
            MediaCache.shared.store(list, key: key)
            UserStateOverrides.shared.serverAnswered(list, settled: settled)
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            episodesError = error.localizedDescription
        }
        if seasonId == nil {
            switch item.kind {
            case .season: seasonId = item.ref.itemId
            case .episode: seasonId = item.seasonId
            default: break
            }
        }
        if item.kind == .series {
            let next = try? await client.nextUp(seriesId: seriesId).first
            guard generation == loadGeneration, !Task.isCancelled else { return }
            suggested = next
            if seasonId == nil {
                seasonId = seasons.first(where: { $0.ref.itemId == next?.seasonId })?.ref.itemId
                    ?? seasons.first(where: { $0.index != nil && $0.index == next?.parentIndex })?.ref.itemId
                    ?? seasons.first(where: { ($0.index ?? 0) > 0 })?.ref.itemId
                    ?? seasons.first?.ref.itemId
            }
        }
        await loadEpisodes()
    }

    public func loadEpisodes() async {
        guard let client, let seriesId else { return }
        episodeGeneration &+= 1
        let generation = episodeGeneration
        let sid = seasonId
        func stillCurrent() -> Bool {
            generation == episodeGeneration && sid == seasonId && !Task.isCancelled
        }
        loadingEpisodes = true
        defer { if generation == episodeGeneration && sid == seasonId { loadingEpisodes = false } }
        let key = "\(item.ref.serverId)/episodes/\(seriesId)/\(sid ?? "all")"
        if episodes.isEmpty, let cached = await MediaCache.shared.valueAsync([MediaItem].self, key: key) {
            guard stillCurrent() else { return }
            episodes = cached
        }
        do {
            let list = try await client.episodes(seriesId: seriesId, seasonId: sid)
            guard stillCurrent() else { return }
            episodes = list
            episodesError = nil
            MediaCache.shared.store(list, key: key)
            WorkStore.shared.noteServerState(list)
        } catch is CancellationError {
        } catch {
            if stillCurrent() { episodesError = error.localizedDescription }
        }
    }

    /// Playable children for collections / playlists / folders.
    public var playableChildren: [MediaItem] {
        children.filter { $0.kind.isPlayable }
    }

    /// What Play starts: the item itself, a series/season's next/first episode, or a collection/playlist's first unplayed item.
    public var playTarget: MediaItem? {
        if item.kind.isPlayable { return item }
        if item.kind == .series || item.kind == .season { return nextUp ?? episodes.first }
        if item.kind == .collection || item.kind == .playlist || item.kind == .folder {
            return playableChildren.first { !$0.current.user.played } ?? playableChildren.first
        }
        return nil
    }
}
