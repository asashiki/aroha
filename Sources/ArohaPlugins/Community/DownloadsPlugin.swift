import SwiftUI
import ArohaCore
import ArohaPluginSDK

/// 离线下载 (off by default).
@MainActor
final class DownloadsPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: DownloadsStore.pluginId, name: "离线下载", summary: "把剧集下载到本机离线看",
        symbol: "arrow.down.circle", tint: "#73C785", enabledByDefault: false, category: "工具")

    init() {}

    func activate(_ context: PluginContext) async {
        let store = DownloadsStore.shared
        store.load()
        context.add(SidebarPage(id: "aroha.downloads.page", title: "下载", symbol: "arrow.down.circle", order: 40) { DownloadsPage() })
        context.add(DetailBadge(id: "aroha.downloads.badge", order: 30) { item in
            item.kind.isPlayable ? AnyView(DownloadsBadge(ref: item.ref)) : nil
        })
        context.add(ItemAction(id: "aroha.downloads.action") { item in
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
        store.startQueued()
    }

    func deactivate() {
        DownloadsStore.shared.suspendAll()
    }
}
