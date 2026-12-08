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

    /// Episodes already sent this session (one mark per file, from `.nearlyFinished` or `.ended`).
    private var marked = Set<String>()

    init() {}

    func activate(_ context: PluginContext) async {
        let bgm = BangumiStore.shared
        let settings = context.settings
        bgm.loadFromDisk()
        BangumiLibraryIndex.shared.loadFromDisk()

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
        context.add(DetailSection(id: "aroha.bangumi.section", order: 20) { item in
            guard bgm.token != nil else { return nil }
            switch item.kind {
            case .series, .season, .episode: return AnyView(BangumiDetailSection(item: item))
            default: return nil
            }
        })

        context.onPlayback { [weak self] event in
            switch event {
            case .nearlyFinished(let request):
                self?.mark(request, context: context)
            case .ended(let request, _, let completed) where completed:
                self?.mark(request, context: context)
            default:
                break
            }
        }

        // Quiet refresh, then retry queued marks every five minutes while on.
        context.task {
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
        guard marked.insert(item.id).inserted else { return }
        context.task {
            guard let ref = await BangumiRefs.ref(for: item) else { return }
            let line = await bgm.markWatched(ref, episode: episode)
            if !line.isEmpty, line != "已同步过" { context.toast(line) }
        }
    }
}
