import AppKit
import AVFoundation
import QuartzCore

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

    private var format: DisplayFormat?
    private var layerLent = false
    private var ended = false
    private var endedLayers: CALayer?

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        sampleBufferLayer.videoGravity = .resizeAspect
        sampleBufferLayer.isOpaque = true
        sampleBufferLayer.backgroundColor = NSColor.black.cgColor
        layer?.addSublayer(sampleBufferLayer)
        updateSampleBufferLayer()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    // Clicks and keys belong to the SwiftUI overlay above.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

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

    /// The first frame is up in `format`: EDR for HDR, and picture in picture can start.
    func present(_ format: DisplayFormat) {
        self.format = format
        sampleBufferLayer.showExtendedDynamicRange(format.extendsDynamicRange)
        pictureInPicture.videoShown(width: format.width, height: format.height)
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
        withoutAnimation { layers.forEach { $0.removeFromSuperlayer() } }
        return layers
    }

    func takeLayersBack(_ layers: [CALayer]) {
        guard layerLent else { return }
        layerLent = false
        guard !ended else { return }
        withoutAnimation { layers.forEach { layer?.addSublayer($0) } }
        updateSampleBufferLayer()
    }

    /// The playback ended (before mpv goes): the video's layers are hidden at once and parked, hidden, under the
    /// window's content view until mpv has let go of them (`removeEndedLayers`); picture in picture closes.
    func endPlayback() {
        guard !ended else { return }
        ended = true
        layerLent = false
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

    private func updateSampleBufferLayer() {
        guard !layerLent, !ended else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        sampleBufferLayer.place(in: bounds, scale: scale)
    }

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
