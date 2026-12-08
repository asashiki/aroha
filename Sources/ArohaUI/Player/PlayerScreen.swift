import SwiftUI
import ArohaPlayer
import ArohaPluginSDK

/// CONTRACT: the full-window player (video + plugin overlays + controls + menus). RootView shows it over everything
/// while `PlayerModel.shared.isActive`. The player work package implements it.
public struct PlayerScreen: View {
    public init() {}
    public var body: some View { PlayerVideoView().ignoresSafeArea() }
}
