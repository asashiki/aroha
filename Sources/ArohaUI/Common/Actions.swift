import SwiftUI
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// What cards and pages show: the server's state merged with what this Mac knows (`WorkStore`), plus the edits of this
/// session that the server's lists don't carry yet.
@MainActor @Observable
final class UserStateOverrides {
    static let shared = UserStateOverrides()

    private struct Edit { var favorite: Bool?; var played: Played? }
    /// Only where `WorkStore` has no say: whole series and seasons, music.
    fileprivate struct Played {
        let value: Bool
        /// The mark sent for it, on the season or series itself or on one of its episodes. nil: not sent through
        /// `WorkStore`, or not yet.
        let mark: ItemRef?
        let turn: Int
    }
    private struct Merged { let server: UserState; let ids: [String: String]; let state: UserState }

    private var edits: [ItemRef: Edit] = [:]
    @ObservationIgnored private var turn = 0
    /// Item id currently starting playback (button spinners).
    var starting: ItemRef?
    private var revision = 0
    /// Grids ask for every episode several times per render.
    @ObservationIgnored private var merged: [ItemRef: Merged] = [:]

    private init() {
        let updates = WorkStore.shared.updates()
        Task {
            for await _ in updates {
                // The full-window player covers every card, and it saves its position every ten seconds.
                if !PlayerScreen.shouldPresentFullScreen || PlayerModel.shared.phase == .ended { self.refresh() }
            }
        }
        // Catch up on what was skipped, once every observer has handled the end. The server may answer much later.
        PlayerModel.shared.addObserver { event in
            if case .ended = event { Task { UserStateOverrides.shared.refresh() } }
        }
    }

    private func refresh() {
        merged.removeAll(keepingCapacity: true)
        revision &+= 1
    }

    func state(of item: MediaItem) -> UserState {
        _ = revision
        let ids = item.seriesProviderIds ?? item.providerIds
        var state: UserState
        if let known = merged[item.ref], known.server == item.user, known.ids == ids {
            state = known.state
        } else {
            state = WorkStore.shared.state(of: item, server: item.user)
            merged[item.ref] = Merged(server: item.user, ids: ids, state: state)
        }
        guard let edit = edits[item.ref] else { return state }
        if let favorite = edit.favorite { state.favorite = favorite }
        if let played = edit.played {
            state.played = played.value
            if played.value { state.position = 0; state.unplayedCount = 0 }
        }
        return state
    }

    func setFavorite(_ ref: ItemRef, _ favorite: Bool) { edits[ref, default: Edit()].favorite = favorite }

    /// Returns the edit it replaces, to put back when the server refuses.
    @discardableResult
    fileprivate func setPlayed(_ ref: ItemRef, _ played: Bool, mark: ItemRef? = nil) -> Played? {
        let before = edits[ref]?.played
        turn += 1
        edits[ref, default: Edit()].played = Played(value: played, mark: mark, turn: turn)
        return before
    }

    fileprivate func putBack(_ before: Played?, at ref: ItemRef) { edits[ref, default: Edit()].played = before }

    /// The same edit on the seasons or series these episodes belong to.
    fileprivate func setPlayed(_ container: KeyPath<MediaItem, String?>, of episodes: [MediaItem], _ played: Bool, mark: ItemRef) {
        let refs = Set(episodes.compactMap { episode in
            episode[keyPath: container].map { ItemRef(serverId: episode.ref.serverId, itemId: $0) }
        })
        for ref in refs { setPlayed(ref, played, mark: mark) }
    }

    /// Seasons and series whose mark their server has by now, so an answer to a request sent from here on includes it.
    /// Take this before asking the server.
    func settled() -> [ItemRef: Int] {
        edits.compactMapValues { edit in
            edit.played.flatMap { played in
                played.mark.flatMap { WorkStore.shared.isWaiting($0) ? nil : played.turn }
            }
        }
    }

    /// Items fresh from the server, not from a cache: they replace the edits that were settled when they were asked for.
    func serverAnswered(_ items: [MediaItem], settled: [ItemRef: Int]) {
        for ref in items.map(\.ref) {
            if let turn = settled[ref], edits[ref]?.played?.turn == turn { edits[ref]?.played = nil }
        }
    }
}

extension MediaItem {
    /// The item with the merged played state and position, for display. Play and mark the server's own item.
    @MainActor var current: MediaItem {
        var copy = self
        copy.user = UserStateOverrides.shared.state(of: self)
        return copy
    }

    /// The progress bar: none for something watched, unless it is being watched again. Ask a `current` item.
    var shownProgress: Double? { user.played && !resumes ? nil : progress }

    /// Servers can list announced episodes that have no file yet. A day of slack covers time zones.
    fileprivate var hasAired: Bool { premiereDate.map { $0 < Date().addingTimeInterval(86400) } ?? true }
}

@MainActor
enum Actions {
    static func client(_ item: MediaItem) -> (any MediaServerClient)? { ServerManager.shared.client(item.ref.serverId) }

    static func play(_ item: MediaItem, resume: Bool? = nil) async {
        let overrides = UserStateOverrides.shared
        overrides.starting = item.ref
        defer { if overrides.starting == item.ref { overrides.starting = nil } }
        do {
            try await PlaybackLauncher.shared.play(item, resume: resume)
        } catch {
            AppState.shared.toast("无法播放：\(error.localizedDescription)")
        }
    }

    static func play(queue: [MediaItem], startAt index: Int) async {
        do {
            try await PlaybackLauncher.shared.play(queue: queue, startAt: index)
        } catch {
            AppState.shared.toast("无法播放：\(error.localizedDescription)")
        }
    }

    /// A manual mark is kept on this Mac first, then sent to the item's server, later if it can't be reached now.
    static func setPlayed(_ item: MediaItem, _ played: Bool) async {
        guard let client = client(item) else { return }
        let overrides = UserStateOverrides.shared
        let done = played ? "已标记为看过" : "已标记为未看"
        switch item.kind {
        case .series, .season:
            let before = overrides.setPlayed(item.ref, played)
            do {
                let covered = try await episodes(of: item, client).filter { !played || $0.hasAired }
                WorkStore.shared.setWatched(covered, container: item, played)
                overrides.setPlayed(item.ref, played, mark: item.ref)
                overrides.setPlayed(\.seasonId, of: covered, played, mark: item.ref)
                if !played { overrides.setPlayed(\.seriesId, of: covered, false, mark: item.ref) }
            } catch {
                overrides.putBack(before, at: item.ref)
                AppState.shared.toast("操作失败：\(error.localizedDescription)")
                return
            }
        default:
            guard WorkQuery(item) != nil else {
                // Music and collections: the server is the only record.
                let before = overrides.setPlayed(item.ref, played)
                do {
                    try await client.setPlayed(item.ref.itemId, played)
                    AppState.shared.toast(done)
                } catch {
                    overrides.putBack(before, at: item.ref)
                    AppState.shared.toast("操作失败：\(error.localizedDescription)")
                }
                return
            }
            WorkStore.shared.setWatched([item], played)
            // One unwatched episode leaves the whole unwatched. A watched one says nothing about the others.
            if !played {
                overrides.setPlayed(\.seasonId, of: [item], false, mark: item.ref)
                overrides.setPlayed(\.seriesId, of: [item], false, mark: item.ref)
            }
        }
        let sent = await PlaybackLauncher.shared.syncWatched(server: item.ref.serverId)
        AppState.shared.toast(sent ? done : done + "，稍后同步到服务器")
    }

    private static func episodes(of item: MediaItem, _ client: any MediaServerClient) async throws -> [MediaItem] {
        if item.kind == .series { return try await client.episodes(seriesId: item.ref.itemId, seasonId: nil) }
        guard let series = item.seriesId ?? item.parentId else { return try await client.children(of: item.ref.itemId) }
        return try await client.episodes(seriesId: series, seasonId: item.ref.itemId)
    }

    static func setFavorite(_ item: MediaItem, _ favorite: Bool) async {
        guard let client = client(item) else { return }
        let overrides = UserStateOverrides.shared
        let before = overrides.state(of: item).favorite
        overrides.setFavorite(item.ref, favorite)
        do {
            try await client.setFavorite(item.ref.itemId, favorite)
            AppState.shared.toast(favorite ? "已加入收藏" : "已取消收藏")
        } catch {
            overrides.setFavorite(item.ref, before)
            AppState.shared.toast("操作失败：\(error.localizedDescription)")
        }
    }
}

/// Right-click menu of an item anywhere (poster, episode row): play, mark played, favourite, open, plugin actions.
struct ItemContextMenu: View {
    let item: MediaItem

    var body: some View {
        let current = item.current
        let state = current.user
        if item.kind.isPlayable {
            Button { Task { await Actions.play(item) } } label: {
                Label(current.resumes ? "继续播放" : "播放", systemImage: "play.fill")
            }
            if current.resumes {
                Button { Task { await Actions.play(item, resume: false) } } label: { Label("从头播放", systemImage: "gobackward") }
            }
        }
        if item.kind != .track, item.kind != .liveChannel {
            Button { AppState.shared.push(.item(item)) } label: { Label("查看详情", systemImage: "info.circle") }
        }
        if item.kind == .episode, let seriesId = item.seriesId {
            Button {
                var series = MediaItem(ref: ItemRef(serverId: item.ref.serverId, itemId: seriesId), kind: .series, title: item.seriesTitle ?? "")
                series.images = item.imageFallbackTags
                AppState.shared.push(.item(series))
            } label: { Label("前往剧集", systemImage: "tv") }
        }
        Divider()
        if item.kind != .person, item.kind != .liveChannel {
            Button { Task { await Actions.setPlayed(item, !state.played) } } label: {
                Label(state.played ? "标记为未看" : "标记为看过", systemImage: state.played ? "eye.slash" : "eye")
            }
            if !item.isLocalShow {
                Button { Task { await Actions.setFavorite(item, !state.favorite) } } label: {
                    Label(state.favorite ? "取消收藏" : "收藏", systemImage: state.favorite ? "heart.slash" : "heart")
                }
            }
        }
        let plugin = PluginHost.shared.itemActions.compactMap { $0.make(item) }
        if !plugin.isEmpty {
            Divider()
            PluginMenuContent(plugin)
        }
    }
}
