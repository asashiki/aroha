import SwiftUI
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// 弹弹play 弹幕 (on by default).
@MainActor
final class DanmakuPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: DanmakuStore.pluginId, name: "弹弹play 弹幕", summary: "自动匹配剧集并加载弹幕，支持避让字幕与手动搜索",
        symbol: "text.bubble", tint: "#5CCCDB", enabledByDefault: true, category: "弹幕")

    init() {}

    func activate(_ context: PluginContext) async {
        let dm = DanmakuStore.shared
        dm.migrateV1()

        context.add(PlayerOverlay(id: "aroha.danmaku.layer", layer: .belowControls, interactive: false) { _ in
            DanmakuLayer()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        })
        context.add(PlayerOverlay(id: "aroha.danmaku.hud", layer: .hud, interactive: true) { _ in
            DanmakuHUD()
        })
        context.add(PlayerControl(id: "aroha.danmaku.button", order: 10, fallbackMenu: Self.menu()) { _ in
            DanmakuButton()
        })
        context.add(PlayerMenuEntry(id: "aroha.danmaku.menu", placement: .both, order: 10) { _ in Self.menu() })

        context.onPlayback { event in
            switch event {
            case .willLoad(let request), .started(let request, _):
                dm.play(DanmakuStore.target(for: request))
            case .ended:
                dm.stop()
            default:
                break
            }
        }
        // Already playing when switched on.
        if let request = context.player.request { dm.play(DanmakuStore.target(for: request)) }
    }

    func deactivate() {
        DanmakuStore.shared.stop()
        PlayerModel.shared.holdControls("aroha.danmaku.panel", false)
        PlayerModel.shared.holdControls("aroha.danmaku.inline", false)
    }

    static func menu() -> PluginMenuItem {
        let dm = DanmakuStore.shared
        return PluginMenuItem(id: "aroha.danmaku.menu", title: "弹幕", symbol: "text.bubble", kind: .submenu([
            PluginMenuItem(id: "aroha.danmaku.show", title: "显示弹幕", kind: .toggle(isOn: { dm.enabled }, set: { dm.enabled = $0 })),
            PluginMenuItem(id: "aroha.danmaku.reload", title: "重新加载弹幕", symbol: "arrow.clockwise",
                           kind: .action { dm.reload() }),
            PluginMenuItem(id: "aroha.danmaku.manual", title: "手动匹配弹幕…", symbol: "magnifyingglass",
                           kind: .action { dm.bannerShown = false; dm.inlinePanel = true }),
        ]))
    }
}

/// 弹幕繁转简 (off by default): converts loaded and future danmaku to Simplified Chinese at once; off restores them.
@MainActor
final class DanmakuS2TPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: DanmakuS2T.pluginId, name: "弹幕繁转简", summary: "把繁体弹幕即时转换成简体，开关立即生效，不用重新加载",
        symbol: "character.textbox.zh", tint: "#66BDCC", enabledByDefault: false, category: "弹幕")

    init() {}
    func activate(_ context: PluginContext) async { DanmakuS2T.set(true) }
    func deactivate() { DanmakuS2T.set(false) }
}

struct DanmakuS2TConfigView: View {
    var body: some View {
        Form {
            Text("开启后，已加载和之后加载的繁体弹幕都会转换成简体；关闭即恢复原文。").foregroundStyle(.secondary)
        }
        .formStyle(.grouped)
    }
}
