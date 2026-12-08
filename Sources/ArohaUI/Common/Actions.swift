import SwiftUI
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// Local edits of user state (played / favourite) made in this session, so every card and page shows them at once,
/// before the server's lists are refetched.
@MainActor @Observable
final class UserStateOverrides {
    static let shared = UserStateOverrides()
    private(set) var states: [ItemRef: UserState] = [:]
    /// Item id currently starting playback (button spinners).
    var starting: ItemRef?
    private init() {}

    func state(of item: MediaItem) -> UserState { states[item.ref] ?? item.user }
    func set(_ ref: ItemRef, _ state: UserState) { states[ref] = state }
}

extension MediaItem {
    /// The item with this session's local played / favourite edits applied.
    @MainActor var current: MediaItem {
        var copy = self
        copy.user = UserStateOverrides.shared.state(of: self)
        return copy
    }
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

    static func setPlayed(_ item: MediaItem, _ played: Bool) async {
        guard let client = client(item) else { return }
        let before = UserStateOverrides.shared.state(of: item)
        var after = before
        after.played = played
        if played { after.position = 0; after.unplayedCount = 0 }
        UserStateOverrides.shared.set(item.ref, after)
        do {
            try await client.setPlayed(item.ref.itemId, played)
            AppState.shared.toast(played ? "已标记为看过" : "已标记为未看")
        } catch {
            UserStateOverrides.shared.set(item.ref, before)
            AppState.shared.toast("操作失败：\(error.localizedDescription)")
        }
    }

    static func setFavorite(_ item: MediaItem, _ favorite: Bool) async {
        guard let client = client(item) else { return }
        let before = UserStateOverrides.shared.state(of: item)
        var after = before
        after.favorite = favorite
        UserStateOverrides.shared.set(item.ref, after)
        do {
            try await client.setFavorite(item.ref.itemId, favorite)
            AppState.shared.toast(favorite ? "已加入收藏" : "已取消收藏")
        } catch {
            UserStateOverrides.shared.set(item.ref, before)
            AppState.shared.toast("操作失败：\(error.localizedDescription)")
        }
    }
}

/// Right-click menu of an item anywhere (poster, episode row): play, mark played, favourite, open, plugin actions.
struct ItemContextMenu: View {
    let item: MediaItem

    var body: some View {
        let state = UserStateOverrides.shared.state(of: item)
        if item.kind.isPlayable {
            Button { Task { await Actions.play(item) } } label: {
                Label(item.progress != nil ? "继续播放" : "播放", systemImage: "play.fill")
            }
            if item.progress != nil {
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
            Button { Task { await Actions.setFavorite(item, !state.favorite) } } label: {
                Label(state.favorite ? "取消收藏" : "收藏", systemImage: state.favorite ? "heart.slash" : "heart")
            }
        }
        let plugin = PluginHost.shared.itemActions.compactMap { $0.make(item) }
        if !plugin.isEmpty {
            Divider()
            PluginMenuContent(plugin)
        }
    }
}
