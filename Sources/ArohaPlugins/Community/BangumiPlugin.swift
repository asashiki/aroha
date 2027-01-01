import SwiftUI
import ArohaBangumi
import ArohaCore
import ArohaPluginSDK

/// Bangumi 追番.
@MainActor
final class BangumiPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: BangumiStore.pluginId, name: "Bangumi 追番", summary: "看完自动在 Bangumi 标记，详情页显示评分和进度，追番列表直达媒体库",
        symbol: "star.square.on.square", tint: "#F5859E", enabledByDefault: false, category: "追番")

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
        bgm.run(in: context)
    }
}
