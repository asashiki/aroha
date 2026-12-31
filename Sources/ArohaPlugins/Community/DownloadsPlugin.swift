import SwiftUI
import ArohaCore
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK

/// 离线下载 (off by default).
@MainActor
final class DownloadsPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: DownloadsStore.pluginId, name: "离线下载", summary: "把剧集下载到本机离线观看，播放时自动优先读取本地文件",
        symbol: "arrow.down.circle", tint: "#73C785", enabledByDefault: false, category: "工具")

    private var context: PluginContext?
    private var rewriterId: UUID?

    init() {}

    func activate(_ context: PluginContext) async {
        self.context = context
        let store = DownloadsStore.shared
        store.load()
        context.add(SidebarPage(id: "aroha.downloads.page", title: "下载", symbol: "arrow.down.circle", order: 40) { DownloadsPage() })
        context.add(DetailBadge(id: "aroha.downloads.badge", order: 30) { item in
            guard item.kind.isPlayable, let r = store.record(item.ref), r.state != .failed else { return nil }
            return AnyView(DownloadsBadge(ref: item.ref))
        })
        context.add(ItemAction(id: "aroha.downloads.action") { item in
            guard store.offers(item) else { return nil }
            switch item.kind {
            case .movie, .episode, .video, .musicVideo:
                if let r = store.record(item.ref), r.state != .failed {
                    return r.state == .done
                        ? PluginMenuItem(id: "aroha.downloads.delete", title: "删除下载", symbol: "trash", kind: .action { store.delete(r.id) })
                        : PluginMenuItem(id: "aroha.downloads.cancel", title: "取消下载", symbol: "xmark.circle", kind: .action { store.delete(r.id) })
                }
                return PluginMenuItem(id: "aroha.downloads.add", title: "下载", symbol: "arrow.down.circle", kind: .action { store.enqueue(item) })
            case .season, .series:
                return PluginMenuItem(id: "aroha.downloads.all", title: "下载全部剧集", symbol: "arrow.down.circle", kind: .action {
                    Task { @MainActor in context.toast(await store.enqueueAll(of: item)) }
                })
            default:
                return nil
            }
        })

        // Prefer the downloaded local copy while keeping full MediaItem metadata (Danmaku, Bangumi, Quality all work offline).
        rewriterId = context.player.addRequestRewriter { store.local($0) }

        store.startQueued()
    }

    func deactivate() {
        if let rewriterId { context?.player.removeRequestRewriter(rewriterId) }
        rewriterId = nil
        context = nil
        DownloadsStore.shared.suspendAll()
    }
}

extension DownloadsStore {
    private static let settings = PluginSettings(pluginId: pluginId)

    static let shared = DownloadsStore {
        if settings.string("location") == "plugin" {
            return ArohaPaths.ensure(ArohaPaths.pluginData(pluginId).appendingPathComponent("Files", isDirectory: true))
        }
        let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask)[0]
        return ArohaPaths.ensure(movies.appendingPathComponent("Aroha", isDirectory: true))
    }

    /// Where new downloads go: `~/Movies/Aroha` (default) or the plugin's data folder.
    var location: String {
        get { Self.settings.string("location") ?? "movies" }
        set { Self.settings.set("location", newValue) }
    }
}
