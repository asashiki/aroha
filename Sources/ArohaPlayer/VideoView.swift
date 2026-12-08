import SwiftUI
import AppKit

/// CONTRACT: the SwiftUI view showing `PlayerModel.shared`'s video. Plugins' overlays sit above it in the player
/// screen. The player module replaces the body with the real `VideoSurface`.
public struct PlayerVideoView: NSViewRepresentable {
    public init() {}
    public func makeNSView(context: Context) -> NSView { let v = NSView(); v.wantsLayer = true; v.layer?.backgroundColor = .black; return v }
    public func updateNSView(_ nsView: NSView, context: Context) {}
}
