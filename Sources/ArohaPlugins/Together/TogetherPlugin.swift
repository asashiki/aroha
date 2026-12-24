import SwiftUI
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// 一起看 (off by default).
@MainActor
final class TogetherPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: TogetherRoom.pluginID, name: "一起看", summary: "和朋友同步看同一集，可以连麦和打字",
        symbol: "person.2", tint: "#7A91F2", enabledByDefault: false, category: "社交")

    init() {}

    func activate(_ context: PluginContext) async {
        context.add(PlayerControl(id: "aroha.together.button", order: 30, fallbackMenu: PluginMenuItem(
            id: "aroha.together.menu", title: "一起看", symbol: "person.2",
            kind: .action { TogetherRoom.shared.copyInvitation() })) { _ in TogetherControl() })
        context.add(PlayerOverlay(id: "aroha.together.overlay", layer: .top, interactive: true) { _ in TogetherLayer() })
    }

    func deactivate() { TogetherRoom.shared.leave() }
}

/// Everything drawn over the film. Nothing while alone.
private struct TogetherLayer: View {
    var body: some View {
        if TogetherRoom.shared.isInRoom {
            ZStack {
                TogetherChat()
                TogetherOverlay()
            }
        }
    }
}

/// Everything drawn over the main window, whether the module is on or off and whether there is a server or not: the bar
/// while no film is on screen, the question about the room's episode, and the join window.
struct TogetherWindow: View {
    var body: some View {
        let room = TogetherRoom.shared
        ZStack(alignment: .bottomTrailing) {
            Color.clear.allowsHitTesting(false)
            // The question waits for an answer, as the join window does. The bar stays within reach; a film needs no shade.
            if room.showsBar, let lookup = room.lookup, lookup != .searching { Color.black.opacity(0.45).ignoresSafeArea() }
            if room.showsBar { TogetherBar() }
            if room.lookup != nil { TogetherLookup().frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .sheet(isPresented: Binding(get: { room.invitation != nil }, set: { if !$0 { room.invitation = nil } })) {
            if let invite = room.invitation { TogetherJoin(invite: invite) }
        }
    }
}
