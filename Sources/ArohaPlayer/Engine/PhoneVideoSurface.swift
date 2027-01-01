#if os(iOS)
import ArohaCore
import AVFoundation
import SwiftUI
import UIKit

/// The iPhone's and iPad's counterpart of the Mac's `VideoSurface`: the view mpv presents into, `sampleBufferLayer`
/// being its `wid`. vo_avfoundation puts its subtitle layer beside that one, into the view's own layer.
@MainActor
final class VideoSurface: UIView {
    let sampleBufferLayer = AVSampleBufferDisplayLayer()
    var renderLayer: CALayer { sampleBufferLayer }

    private(set) lazy var pictureInPicture = PictureInPicture(surface: self)

    /// The layer was flushed after the app came back, and a paused frame has to be decoded again.
    var onNeedsRedrawPausedFrame: (() -> Void)?
    /// Nothing covers a film on a phone.
    let isCovered = false

    private var format: DisplayFormat?
    private var zoomMode: VideoZoomMode = .fit
    private var ended = false
    private var endedLayers: CALayer?
    private var observer: (any NSObjectProtocol)?
    private var subtitleShift: CGFloat = 0

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 640, height: 360))
        backgroundColor = .black
        isUserInteractionEnabled = false
        sampleBufferLayer.videoGravity = .resizeAspect
        sampleBufferLayer.isOpaque = true
        sampleBufferLayer.backgroundColor = UIColor.black.cgColor
        layer.addSublayer(sampleBufferLayer)
        observer = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.cameBack() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        placeLayer()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeLayer()
    }

    /// The first frame (or a change of format in the middle of a file) is up.
    func present(_ format: DisplayFormat) {
        self.format = format
        sampleBufferLayer.showExtendedDynamicRange(format.extendsDynamicRange)
        pictureInPicture.videoShown(width: format.width, height: format.height)
        applyZoom()
    }

    func applyZoomMode(_ mode: VideoZoomMode) {
        zoomMode = mode
        applyZoom()
    }

    /// Moves what mpv shows beside the film. mpv puts that layer back in its place at any time, so everything is moved, and
    /// the film back again.
    func shiftSubtitles(by x: CGFloat) {
        guard !ended, x != subtitleShift else { return }
        let before = [layer.presentation()?.sublayerTransform ?? layer.sublayerTransform,
                      sampleBufferLayer.presentation()?.transform ?? sampleBufferLayer.transform]
        subtitleShift = x
        withoutAnimation {
            layer.sublayerTransform = CATransform3DMakeTranslation(x, 0, 0)
            applyZoom()
            // Both with the same timing, so that the film stands still while the subtitles slide.
            for (moved, path, start) in [(layer, "sublayerTransform", before[0]), (sampleBufferLayer as CALayer, "transform", before[1])] {
                let slide = CABasicAnimation(keyPath: path)
                slide.fromValue = NSValue(caTransform3D: start)
                slide.duration = 0.3
                slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                moved.add(slide, forKey: "subtitleShift")
            }
        }
    }

    /// The playback ended, before mpv goes: its layers are hidden at once, and stay in the window until mpv has let go.
    func endPlayback() {
        guard !ended else { return }
        ended = true
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        pictureInPicture.stop()
        let layers = layer.sublayers ?? []
        withoutAnimation { layers.forEach { $0.isHidden = true } }
        guard let window else { return }
        let holder = CALayer()
        holder.isHidden = true
        withoutAnimation {
            layers.forEach(holder.addSublayer)
            window.layer.addSublayer(holder)
        }
        endedLayers = holder
        ParkedPictures.add()
    }

    func removeEndedLayers() {
        guard let endedLayers else { return }
        self.endedLayers = nil
        withoutAnimation { endedLayers.removeFromSuperlayer() }
        ParkedPictures.remove()
    }

    private func cameBack() {
        let renderer = sampleBufferLayer.sampleBufferRenderer
        guard renderer.status == .failed || renderer.requiresFlushToResumeDecoding else { return }
        renderer.flush()
        Log.info("player", "display layer flushed to resume decoding")
        onNeedsRedrawPausedFrame?()
    }

    private func placeLayer() {
        guard !ended else { return }
        sampleBufferLayer.place(in: bounds, scale: window?.screen.scale ?? traitCollection.displayScale)
        applyZoom()
    }

    private func applyZoom() {
        guard !ended else { return }
        withoutAnimation {
            clipsToBounds = sampleBufferLayer.show(zoomMode, format, in: bounds)
            if subtitleShift != 0 {
                sampleBufferLayer.transform = CATransform3DConcat(sampleBufferLayer.transform, CATransform3DMakeTranslation(-subtitleShift, 0, 0))
            }
        }
    }

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}

/// CONTRACT: as on the Mac, the SwiftUI view showing `PlayerModel.shared`'s video.
public struct PlayerVideoView: UIViewRepresentable {
    public init() {}

    public func makeUIView(context: Context) -> UIView {
        let container = VideoContainerView()
        container.attach(PlayerModel.shared.surface)
        return container
    }

    public func updateUIView(_ view: UIView, context: Context) {
        // Reading the generation makes SwiftUI call this again when the surface changes.
        _ = PlayerModel.shared.surfaceGeneration
        (view as? VideoContainerView)?.attach(PlayerModel.shared.surface)
    }
}

/// Black, and keeps the surface at its size. Touches go to SwiftUI.
private final class VideoContainerView: UIView {
    private weak var surface: VideoSurface?

    init() {
        super.init(frame: .zero)
        backgroundColor = .black
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func attach(_ surface: VideoSurface?) {
        guard surface !== self.surface else { return }
        self.surface?.removeFromSuperview()
        self.surface = surface
        guard let surface else { return }
        surface.frame = bounds
        surface.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(surface)
    }
}
#endif
