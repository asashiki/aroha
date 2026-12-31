#if os(macOS)
import AppKit
import SwiftUI

/// CONTRACT: the SwiftUI view showing `PlayerModel.shared`'s video. Plugins' overlays sit above it in the player
/// screen. Hosts the current engine's `VideoSurface` (a new one per playback) in a plain black container.
public struct PlayerVideoView: NSViewRepresentable {
    public init() {}

    public func makeNSView(context: Context) -> NSView {
        let container = VideoContainerView()
        container.attach(PlayerModel.shared.surface)
        container.follow()
        return container
    }

    public func updateNSView(_ nsView: NSView, context: Context) {
        // Reading the generation makes SwiftUI call this again when the surface changes.
        _ = PlayerModel.shared.surfaceGeneration
        (nsView as? VideoContainerView)?.attach(PlayerModel.shared.surface)
    }
}

/// Black container keeping the surface at its size. Clicks go through to SwiftUI.
final class VideoContainerView: NSView {
    private weak var surface: VideoSurface?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Swaps in the model's surface whenever a new playback makes one.
    @MainActor
    func follow() {
        withObservationTracking {
            _ = PlayerModel.shared.surfaceGeneration
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.attach(PlayerModel.shared.surface)
                    self.follow()
                }
            }
        }
    }

    @MainActor
    func attach(_ surface: VideoSurface?) {
        guard surface !== self.surface else { return }
        // An ended surface parks its own layers in the window (VideoSurface.endPlayback); the view itself may go.
        self.surface?.removeFromSuperview()
        self.surface = surface
        guard let surface else { return }
        surface.frame = bounds
        surface.autoresizingMask = [.width, .height]
        addSubview(surface)
    }
}
#endif
