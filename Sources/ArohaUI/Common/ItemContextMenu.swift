import SwiftUI
import ArohaCore
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK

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
