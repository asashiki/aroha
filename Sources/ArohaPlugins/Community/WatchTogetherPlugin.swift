import SwiftUI
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// 一起看 (off by default).
@MainActor
final class WatchTogetherPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: WatchTogetherRoom.pluginId, name: "一起看", summary: "和朋友同步播放同一部片",
        symbol: "person.2", tint: "#9E85FA", enabledByDefault: false, category: "社交")

    init() {}

    func activate(_ context: PluginContext) async {
        let room = WatchTogetherRoom.shared
        room.attach(context)
        context.add(PlayerControl(id: "aroha.watch.button", order: 30, fallbackMenu: Self.menu()) { _ in WatchTogetherButton() })
        context.add(PlayerOverlay(id: "aroha.watch.hud", layer: .hud, interactive: false) { _ in WatchTogetherHUD() })
        context.add(PlayerMenuEntry(id: "aroha.watch.menu", placement: .moreMenu, order: 30) { _ in Self.menu() })
    }

    func deactivate() {
        WatchTogetherRoom.shared.detach()
        PlayerModel.shared.holdControls("aroha.watch.panel", false)
    }

    static func menu() -> PluginMenuItem {
        let room = WatchTogetherRoom.shared
        if room.inRoom {
            return PluginMenuItem(id: "aroha.watch.menu", title: "一起看（\(room.peers.count) 人）", symbol: "person.2.fill", kind: .submenu([
                PluginMenuItem(id: "aroha.watch.panel", title: "房间 \(room.code ?? "")…", kind: .action { room.panelOpen = true }),
                PluginMenuItem(id: "aroha.watch.leave", title: "离开房间", kind: .action { room.leave() }),
            ]))
        }
        return PluginMenuItem(id: "aroha.watch.menu", title: "一起看", symbol: "person.2", kind: .submenu([
            PluginMenuItem(id: "aroha.watch.create", title: "在局域网开房间", kind: .action { room.create(relay: false) }),
            PluginMenuItem(id: "aroha.watch.join", title: "加入房间…", kind: .action { room.panelOpen = true }),
        ]))
    }
}
