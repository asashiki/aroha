import SwiftUI
import Observation
import ArohaCore

@MainActor @Observable
final class DetailModel {
    private(set) var item: MediaItem
    private(set) var loadingItem = true
    private(set) var error: String?

    // Series / season / episode
    private(set) var seasons: [MediaItem] = []
    var seasonId: String?
    private(set) var episodes: [MediaItem] = []
    private(set) var loadingEpisodes = false
    private(set) var episodesError: String?
    private(set) var nextUp: MediaItem?

    // Containers (collections, folders, playlists)
    private(set) var children: [MediaItem] = []
    private(set) var loadingChildren = false
    private(set) var similar: [MediaItem] = []

    @ObservationIgnored private var episodesTask: Task<Void, Never>?

    init(item: MediaItem) {
        self.item = item
    }

    static func key(_ ref: ItemRef) -> String { "\(ref.serverId)/item/\(ref.itemId)" }

    var client: (any MediaServerClient)? { ServerManager.shared.client(item.ref.serverId) }

    /// Series id the episode list belongs to.
    var seriesId: String? {
        switch item.kind {
        case .series: item.ref.itemId
        case .season: item.seriesId ?? item.parentId
        case .episode: item.seriesId
        default: nil
        }
    }
    var hasEpisodes: Bool { seriesId != nil }

    func load() async {
        guard let client else { error = "服务器未登录"; loadingItem = false; return }
        let ref = item.ref
        if loadingItem, let cached = await MediaCache.shared.valueAsync(MediaItem.self, key: Self.key(ref)) {
            item = cached
            loadingItem = false
        }
        async let similarTask: [MediaItem] = (try? await client.similar(to: ref.itemId)) ?? []
        do {
            let fresh = try await client.item(ref.itemId)
            item = fresh
            error = nil
            MediaCache.shared.store(fresh, key: Self.key(ref))
        } catch is CancellationError {
            return
        } catch {
            self.error = error.localizedDescription
        }
        loadingItem = false
        if hasEpisodes {
            await loadSeasons()
        } else if item.kind.isContainer {
            loadingChildren = true
            children = (try? await client.children(of: ref.itemId)) ?? []
            loadingChildren = false
        }
        similar = await similarTask
    }

    func selectSeason(_ id: String) {
        guard seasonId != id else { return }
        seasonId = id
        episodesTask?.cancel()
        episodesTask = Task { [weak self] in
            await self?.loadEpisodes()
        }
    }

    func loadSeasons() async {
        guard let client, let seriesId else { return }
        episodesTask?.cancel()
        let key = "\(item.ref.serverId)/seasons/\(seriesId)"
        if seasons.isEmpty, let cached = await MediaCache.shared.valueAsync([MediaItem].self, key: key) { seasons = cached }
        do {
            let list = try await client.seasons(seriesId: seriesId)
            seasons = list
            MediaCache.shared.store(list, key: key)
        } catch is CancellationError {
            return
        } catch {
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
            if let next = try? await client.nextUp(seriesId: seriesId).first { nextUp = next }
            if seasonId == nil {
                seasonId = seasons.first(where: { $0.ref.itemId == nextUp?.seasonId })?.ref.itemId
                    ?? seasons.first(where: { ($0.index ?? 0) > 0 })?.ref.itemId
                    ?? seasons.first?.ref.itemId
            }
        }
        await loadEpisodes()
    }

    func loadEpisodes() async {
        guard let client, let seriesId else { return }
        let sid = seasonId
        let key = "\(item.ref.serverId)/episodes/\(seriesId)/\(sid ?? "all")"
        if let cached = await MediaCache.shared.valueAsync([MediaItem].self, key: key) {
            guard sid == seasonId else { return }
            episodes = cached
        } else {
            guard sid == seasonId else { return }
            episodes = []
        }
        loadingEpisodes = true
        defer { if sid == seasonId { loadingEpisodes = false } }
        do {
            let list = try await client.episodes(seriesId: seriesId, seasonId: sid)
            guard sid == seasonId else { return }
            episodes = list
            episodesError = nil
            MediaCache.shared.store(list, key: key)
            if item.kind == .series, nextUp == nil, seasons.first?.ref.itemId == sid || seasons.isEmpty {
                nextUp = list.first { !$0.user.played } ?? list.first
            }
        } catch is CancellationError {
        } catch {
            if sid == seasonId { episodesError = error.localizedDescription }
        }
    }

    /// Playable children for collections / playlists / folders.
    var playableChildren: [MediaItem] {
        children.filter { $0.kind.isPlayable }
    }

    /// What Play starts: the item itself, a series/season's next/first episode, or a collection/playlist's first unplayed item.
    var playTarget: MediaItem? {
        if item.kind.isPlayable { return item }
        if item.kind == .series { return nextUp ?? episodes.first }
        if item.kind == .season { return episodes.first { !$0.current.user.played } ?? episodes.first }
        if item.kind == .collection || item.kind == .playlist || item.kind == .folder {
            return playableChildren.first { !$0.current.user.played } ?? playableChildren.first
        }
        return nil
    }
}
