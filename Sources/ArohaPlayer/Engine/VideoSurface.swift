import AppKit
import AVFoundation
import QuartzCore
import ArohaCore

/// The view mpv presents into: vo_avfoundation's `AVSampleBufferDisplayLayer`, mpv's `wid`. The view's own layer is
/// the plain container vo_avfoundation adds its subtitle layer to, beside the display layer. HDR shows with EDR.
///
/// Picture in picture borrows the video's layers (`lendLayers`, `takeLayersBack`). When the playback ends,
/// `endPlayback` hides the layers and keeps them in the window until mpv's teardown is done (`removeEndedLayers`): on
/// macOS 27 a display layer that leaves the window while its video receiver is torn down can stop the whole display.
@MainActor
final class VideoSurface: NSView {
    /// The layer handed to mpv as `wid`.
    let sampleBufferLayer = AVSampleBufferDisplayLayer()
    var renderLayer: CALayer { sampleBufferLayer }

    private(set) lazy var pictureInPicture = PictureInPicture(surface: self)

    /// Invoked when the display layer was flushed after sleep/occlusion and a paused frame needs re-decoding.
    var onNeedsRedrawPausedFrame: (() -> Void)?

    private var format: DisplayFormat?
    private var zoomMode: VideoZoomMode = .fit
    private var layerLent = false
    private var ended = false
    private var endedLayers: CALayer?
    private var windowObservers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var appObservers: [NSObjectProtocol] = []

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        sampleBufferLayer.videoGravity = .resizeAspect
        sampleBufferLayer.isOpaque = true
        sampleBufferLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(sampleBufferLayer)
        updateSampleBufferLayer()
        installWakeObservers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // Clicks and keys belong to the SwiftUI overlay above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeWindowObservers()
        guard let window, !ended else { return }
        let observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let win = self.window else { return }
                let visible = win.occlusionState.contains(.visible)
                if self.setOutOfSight(!visible) {
                    self.redrawPausedFrame()
                }
            }
        }
        windowObservers = [observer]
        updateSampleBufferLayer()
    }

    override func layout() {
        super.layout()
        updateSampleBufferLayer()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateSampleBufferLayer()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateSampleBufferLayer()
    }

    /// The first frame (or a mid-file format change) is up in `format`: EDR for HDR, aspect zoom, and PiP.
    func present(_ format: DisplayFormat) {
        self.format = format
        sampleBufferLayer.showExtendedDynamicRange(format.extendsDynamicRange)
        pictureInPicture.videoShown(width: format.width, height: format.height)
        applyZoomTransform()
    }

    /// Updates aspect/zoom presentation on the display layer without losing HDR.
    func applyZoomMode(_ mode: VideoZoomMode) {
        zoomMode = mode
        applyZoomTransform()
    }

    /// Hides the video while out of sight (occluded/sleeping); on return, flushes a failed or stalled renderer.
    /// Returns true if the renderer was flushed and a paused frame should be redrawn.
    @discardableResult
    func setOutOfSight(_ outOfSight: Bool) -> Bool {
        guard !layerLent else { return false }
        guard outOfSight != isHidden else { return false }
        isHidden = outOfSight
        guard !outOfSight, !ended else { return false }
        return flushRendererIfNeeded()
    }

    /// Flushes `sampleBufferRenderer` when `.status == .failed` or `requiresFlushToResumeDecoding`.
    @discardableResult
    func flushRendererIfNeeded() -> Bool {
        guard !ended else { return false }
        let renderer = sampleBufferLayer.sampleBufferRenderer
        guard renderer.status == .failed || renderer.requiresFlushToResumeDecoding else { return false }
        renderer.flush()
        Log.info("player", "display layer flushed to resume decoding")
        return true
    }

    /// Requests the engine to re-present the paused frame (after a display-layer flush or wake recovery).
    func redrawPausedFrame() {
        guard !ended else { return }
        onNeedsRedrawPausedFrame?()
    }

    func displayOutput() -> DisplayOutput {
        guard let screen = window?.screen,
              let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let mode = CGDisplayCopyDisplayMode(CGDirectDisplayID(number.uint32Value)) else { return DisplayOutput() }
        let rate = mode.refreshRate > 0 ? mode.refreshRate : Double(screen.maximumFramesPerSecond)
        return DisplayOutput(width: mode.pixelWidth, height: mode.pixelHeight, refreshRate: rate > 0 ? rate : nil)
    }

    var frameInWindow: NSRect { convert(bounds, to: nil) }

    func lendLayers() -> [CALayer]? {
        guard !layerLent, !ended, let layers = layer?.sublayers, !layers.isEmpty else { return nil }
        layerLent = true
        isHidden = false
        withoutAnimation { layers.forEach { $0.removeFromSuperlayer() } }
        return layers
    }

    func takeLayersBack(_ layers: [CALayer]) {
        guard layerLent else { return }
        layerLent = false
        guard !ended else { return }
        withoutAnimation { layers.forEach { layer?.addSublayer($0) } }
        updateSampleBufferLayer()
        if flushRendererIfNeeded() { redrawPausedFrame() }
    }

    /// The playback ended (before mpv goes): the video's layers are hidden at once and parked, hidden, under the
    /// window's content view until mpv has let go of them (`removeEndedLayers`); picture in picture closes.
    func endPlayback() {
        guard !ended else { return }
        ended = true
        layerLent = false
        removeAllObservers()
        let videoLayers = sampleBufferLayer.superlayer?.sublayers ?? [sampleBufferLayer]
        withoutAnimation { videoLayers.forEach { $0.isHidden = true } }
        if let windowLayer = window?.contentView?.layer {
            let holder = CALayer()
            holder.isHidden = true
            withoutAnimation {
                videoLayers.forEach { holder.addSublayer($0) }
                windowLayer.addSublayer(holder)
            }
            endedLayers = holder
        }
        pictureInPicture.stop()
    }

    /// mpv has let go of the layers and their hidden frame is on screen: they leave the window.
    func removeEndedLayers() {
        guard let endedLayers else { return }
        self.endedLayers = nil
        withoutAnimation { endedLayers.removeFromSuperlayer() }
    }

    private func installWakeObservers() {
        let wsCenter = NSWorkspace.shared.notificationCenter
        let wakeNames: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
        ]
        workspaceObservers = wakeNames.map { name in
            wsCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.flushRendererIfNeeded() { self.redrawPausedFrame() }
                }
            }
        }
        let appObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.flushRendererIfNeeded() { self.redrawPausedFrame() }
            }
        }
        appObservers = [appObserver]
    }

    private func removeWindowObservers() {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers = []
    }

    private func removeAllObservers() {
        removeWindowObservers()
        appObservers.forEach(NotificationCenter.default.removeObserver)
        appObservers = []
        let wsCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers.forEach(wsCenter.removeObserver)
        workspaceObservers = []
    }

    private func updateSampleBufferLayer() {
        guard !layerLent, !ended else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        sampleBufferLayer.place(in: bounds, scale: scale)
        applyZoomTransform()
    }

    private func applyZoomTransform() {
        guard !layerLent, !ended else { return }
        switch zoomMode {
        case .fit:
            clipsToBounds = false
            sampleBufferLayer.applyPresentation(gravity: .resizeAspect)
        case .fill:
            clipsToBounds = true
            sampleBufferLayer.applyPresentation(gravity: .resizeAspectFill)
        case .aspect16x9:
            applyForcedAspect(16.0 / 9.0)
        case .aspect4x3:
            applyForcedAspect(4.0 / 3.0)
        }
    }

    private func applyForcedAspect(_ targetAspect: CGFloat) {
        guard let format, format.width > 0, format.height > 0, bounds.width > 0, bounds.height > 0 else {
            clipsToBounds = false
            sampleBufferLayer.applyPresentation(gravity: .resizeAspect)
            return
        }
        let srcAspect = CGFloat(format.width) / CGFloat(format.height)
        let srcRect = AVMakeRect(aspectRatio: CGSize(width: srcAspect, height: 1), insideRect: bounds)
        let targetRect = AVMakeRect(aspectRatio: CGSize(width: targetAspect, height: 1), insideRect: bounds)
        guard srcRect.width > 0, srcRect.height > 0 else { return }
        let sx = targetRect.width / srcRect.width
        let sy = targetRect.height / srcRect.height
        clipsToBounds = true
        sampleBufferLayer.applyPresentation(gravity: .resizeAspect, scaleX: sx, scaleY: sy)
    }

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
