import SwiftUI
import ArohaCore
import ArohaPluginSDK

/// Bangumi 追番 (on by default).
@MainActor
final class BangumiPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: BangumiStore.pluginId, name: "Bangumi 追番", summary: "看完自动在 Bangumi 标记，详情页显示评分和进度，追番列表直达媒体库",
        symbol: "star.square.on.square", tint: "#F5859E", enabledByDefault: true, category: "追番")

    init() {}

    func activate(_ context: PluginContext) async {
        let bgm = BangumiStore.shared
        let settings = context.settings

        context.add(SidebarPage(id: "aroha.bangumi.watching", title: "追番", symbol: "star.square.on.square", order: 20) {
            BangumiWatchingPage()
        })
        context.add(HomeShelf(id: "aroha.bangumi.home", order: 15) {
            guard settings.bool("showOnHome", default: true), bgm.token != nil, !bgm.watching.isEmpty else { return nil }
            return AnyView(BangumiHomeShelf())
        })
        context.add(DetailBadge(id: "aroha.bangumi.badge", order: 10) { item in
            switch item.kind {
            case .series, .season, .episode, .movie: AnyView(BangumiDetailBadge(item: item))
            default: nil
            }
        })
        context.add(Watchlist(id: "aroha.bangumi.watching", works: { bgm.followed }, episodes: { await bgm.episodeCount($0) },
                              locate: { await bgm.locate($0) }, noteWatched: { await bgm.noteWatched($0) },
                              linkCopies: { await bgm.linkCopies(of: $0) }))

        // Finished in Aroha, or marked by hand. On disk first; sending must not hold up the next one.
        let changes = WorkStore.shared.watchChanges()
        context.task { [weak context] in
            for await change in changes {
                guard change.isManual || settings.bool("autoMark", default: true) else { continue }
                await bgm.queue(change)
                context?.task { await bgm.flushPending() }
            }
        }

        // Preload disk caches off MainActor, quiet refresh, then retry queued marks every five minutes while on.
        context.task {
            await bgm.loadFromDiskAsync()
            await BangumiLibraryIndex.shared.loadFromDiskAsync()
            await bgm.silentRefresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { break }
                await bgm.flushPending()
            }
        }
    }
}
