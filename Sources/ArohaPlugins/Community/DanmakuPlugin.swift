import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// 弹幕 (on by default, includes built-in Traditional -> Simplified conversion).
@MainActor
final class DanmakuPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: DanmakuStore.pluginId, name: "弹幕", summary: "自动匹配剧集加载弹弹play 与自建源弹幕，支持避让字幕、繁转简与手动搜索",
        symbol: "text.bubble", tint: "#5CCCDB", enabledByDefault: true, category: "弹幕")

    init() {}

    func activate(_ context: PluginContext) async {
        let dm = DanmakuStore.shared
        dm.migrateV1()
        DanmakuS2T.set(dm.simplifiedChinese)

        context.add(PlayerOverlay(id: "aroha.danmaku.layer", layer: .belowControls, interactive: false) { _ in
            DanmakuLayer()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        })
        context.add(PlayerOverlay(id: "aroha.danmaku.hud", layer: .hud, interactive: true) { _ in
            DanmakuHUD()
        })
        context.add(PlayerControl(id: "aroha.danmaku.button", title: "弹幕", symbol: "text.bubble", order: 20, isFixed: true) { _ in
            DanmakuButton()
        })
        context.add(PlayerMenuEntry(id: "aroha.danmaku.menu", placement: .both, order: 10) { _ in Self.menu() })
        context.add(PlayerAction("danmaku", summary: "打开或关闭弹幕", parameters: [
            ActionParameter("on", .bool, isRequired: true, help: "true 打开，false 关闭"),
        ], phrases: [.init("打开弹幕", ["on": .bool(true)]), .init("关掉弹幕", ["on": .bool(false)]), .init("关闭弹幕", ["on": .bool(false)])],
        state: { .bool(dm.enabled) }) { arguments in
            dm.enabled = arguments["on"]?.bool ?? dm.enabled
            return .object(["on": .bool(dm.enabled)])
        })

        context.onPlayback { event in
            switch event {
            case .willLoad(let request), .started(let request, _):
                dm.play(request)
            case .ended:
                dm.stop()
            default:
                break
            }
        }
        // Already playing when switched on.
        if let request = context.player.request { dm.play(request) }
        context.host.danmaku = dm
    }

    func deactivate() {
        PluginHost.shared.danmaku = nil
        DanmakuStore.shared.stop()
        DanmakuS2T.set(false)
        PlayerModel.shared.danmakuSnapshotProvider = nil
        PlayerModel.shared.holdControls("aroha.danmaku.panel", false)
        PlayerModel.shared.holdControls("aroha.danmaku.inline", false)
    }

    static func menu() -> PluginMenuItem {
        let dm = DanmakuStore.shared
        return PluginMenuItem(id: "aroha.danmaku.menu", title: "弹幕", symbol: "text.bubble", kind: .submenu([
            PluginMenuItem(id: "aroha.danmaku.show", title: "显示弹幕", kind: .toggle(isOn: { dm.enabled }, set: { dm.enabled = $0 })),
            PluginMenuItem(id: "aroha.danmaku.s2t", title: "繁体弹幕转简体", kind: .toggle(isOn: { dm.simplifiedChinese }, set: { dm.simplifiedChinese = $0 })),
            PluginMenuItem(id: "aroha.danmaku.reload", title: "重新加载弹幕", symbol: "arrow.clockwise",
                           kind: .action { dm.reload() }),
            PluginMenuItem(id: "aroha.danmaku.manual", title: "手动匹配弹幕…", symbol: "magnifyingglass",
                           kind: .action { dm.bannerShown = false; dm.inlinePanel = true }),
        ]))
    }
}
