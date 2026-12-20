import SwiftUI
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// Bangumi 追番 (on by default).
@MainActor
final class BangumiPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: BangumiStore.pluginId, name: "Bangumi 追番", summary: "看完自动在 Bangumi 标记，详情页显示评分和进度，追番列表直达媒体库",
        symbol: "star.square.on.square", tint: "#F5859E", enabledByDefault: true, category: "追番")

    /// One mark per playback. A later replay may follow a manual unmark or an account change.
    private var marked: String?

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

        context.onPlayback { [weak self] event in
            switch event {
            case .started:
                self?.marked = nil
            case .nearlyFinished(let request):
                self?.mark(request, context: context)
            case .ended(let request, _, let completed) where completed:
                self?.mark(request, context: context)
            default:
                break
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

    private func mark(_ request: PlaybackRequest, context: PluginContext) {
        let bgm = BangumiStore.shared
        guard context.settings.bool("autoMark", default: true), bgm.token != nil,
              let item = request.item, item.kind == .episode, let episode = item.index else { return }
        guard marked != item.id else { return }
        marked = item.id
        context.task {
            await bgm.loadFromDiskAsync()
            let owner = bgm.user
            guard let ref = await BangumiRefs.ref(for: item), !Task.isCancelled,
                  owner == nil || owner == bgm.user else { return }
            await bgm.markWatched(ref, episode: episode)
        }
    }
}
