#if os(iOS)
import ArohaCore
import AVKit
import Observation

/// Picture in picture with AVKit, which shows the display layer mpv presents into. Leaving the app while a film plays
/// starts it.
@MainActor @Observable
final class PictureInPicture: NSObject {
    private(set) var possible = false
    private(set) var active = false

    @ObservationIgnored private weak var surface: VideoSurface?
    @ObservationIgnored private var controller: AVPictureInPictureController?

    @ObservationIgnored var onPlay: (() -> Void)?
    @ObservationIgnored var onPause: (() -> Void)?
    @ObservationIgnored var isPlaying: () -> Bool = { false }
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?
    /// The small window was closed, instead of going back to the film.
    @ObservationIgnored var onClose: (() -> Void)?
    /// Where the film is and how long it is, in seconds.
    @ObservationIgnored var place: () -> (position: Double, duration: Double) = { (0, 0) }
    @ObservationIgnored var onSkip: ((Double) -> Void)?

    init(surface: VideoSurface) {
        self.surface = surface
        super.init()
    }

    func videoShown(width: Int, height: Int) {
        guard controller == nil, let surface, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        let controller = AVPictureInPictureController(contentSource: .init(sampleBufferDisplayLayer: surface.sampleBufferLayer, playbackDelegate: self))
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        self.controller = controller
        possible = true
    }

    func playingChanged() { controller?.invalidatePlaybackState() }

    func toggle() {
        if active { bringBack() } else { controller?.startPictureInPicture() }
    }

    /// The film goes back to its page.
    func bringBack() {
        guard active else { return }
        changed(false)
        controller?.stopPictureInPicture()
    }

    func stop() {
        controller?.stopPictureInPicture()
        controller?.delegate = nil
        controller = nil
        possible = false
        changed(false)
    }

    private func changed(_ isActive: Bool) {
        guard active != isActive else { return }
        active = isActive
        onActiveChange?(isActive)
    }
}

extension PictureInPicture: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) { changed(true) }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        // Going back to the film has said so before this.
        let isClosed = active
        changed(false)
        if isClosed { onClose?() }
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        Log.warn("player", "picture in picture failed: \(error.localizedDescription)")
        changed(false)
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        changed(false)
        done(true)
    }
}

extension PictureInPicture: @preconcurrency AVPictureInPictureSampleBufferPlaybackDelegate {
    func pictureInPictureController(_ controller: AVPictureInPictureController, setPlaying playing: Bool) {
        if playing { onPlay?() } else { onPause?() }
    }

    /// In the time of the layer, which runs on by itself while mpv stamps every frame for it.
    func pictureInPictureControllerTimeRangeForPlayback(_ controller: AVPictureInPictureController) -> CMTimeRange {
        let (position, duration) = place()
        guard duration > 0, let surface else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
        let now = CMTimebaseGetTime(surface.sampleBufferLayer.timebase)
        return CMTimeRange(start: now - CMTime(seconds: position, preferredTimescale: 600), duration: CMTime(seconds: duration, preferredTimescale: 600))
    }

    func pictureInPictureControllerIsPlaybackPaused(_ controller: AVPictureInPictureController) -> Bool { !isPlaying() }

    func pictureInPictureController(_ controller: AVPictureInPictureController, didTransitionToRenderSize size: CMVideoDimensions) {}

    func pictureInPictureController(_ controller: AVPictureInPictureController, skipByInterval interval: CMTime, completion done: @escaping () -> Void) {
        onSkip?(interval.seconds)
        done()
    }
}
#endif
