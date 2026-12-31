import AVFoundation
import QuartzCore

/// The `AVSampleBufferDisplayLayer` mpv's avfoundation VO presents into (`wid`).
extension AVSampleBufferDisplayLayer {
    /// The layer at the size of `container`, centred in it, at `scale`: bounds and position rather than frame, and no
    /// implicit animation, as the VO tracks the layer's bounds and contentsScale for the output's size in pixels.
    func place(in container: CGRect, scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bounds = CGRect(origin: .zero, size: container.size)
        position = CGPoint(x: container.midX, y: container.midY)
        contentsScale = scale
        CATransaction.commit()
    }

    /// Shows the layer with a gravity and optional stretch transform without implicit animation.
    func applyPresentation(gravity: AVLayerVideoGravity, scaleX: CGFloat = 1, scaleY: CGFloat = 1) {
        let identity = abs(scaleX - 1) < 0.0005 && abs(scaleY - 1) < 0.0005
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if videoGravity != gravity { videoGravity = gravity }
        transform = identity ? CATransform3DIdentity : CATransform3DMakeScale(scaleX, scaleY, 1)
        CATransaction.commit()
    }

    /// Shows the film in `mode`. True when it may reach past `container`, whose view then has to clip.
    func show(_ mode: VideoZoomMode, _ format: DisplayFormat?, in container: CGRect) -> Bool {
        let forced: CGFloat
        switch mode {
        case .fit:
            applyPresentation(gravity: .resizeAspect)
            return false
        case .fill:
            applyPresentation(gravity: .resizeAspectFill)
            return true
        case .aspect16x9: forced = 16.0 / 9.0
        case .aspect4x3: forced = 4.0 / 3.0
        }
        guard let format, format.width > 0, format.height > 0, container.width > 0, container.height > 0 else {
            applyPresentation(gravity: .resizeAspect)
            return false
        }
        let source = AVMakeRect(aspectRatio: CGSize(width: format.width, height: format.height), insideRect: container)
        let target = AVMakeRect(aspectRatio: CGSize(width: forced, height: 1), insideRect: container)
        applyPresentation(gravity: .resizeAspect, scaleX: target.width / source.width, scaleY: target.height / source.height)
        return true
    }

    /// EDR lets the layer show HDR frames above SDR white; off, the system tone-maps them to SDR.
    func showExtendedDynamicRange(_ enabled: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if #available(macOS 26.0, iOS 26.0, *) {
            preferredDynamicRange = enabled ? .high : .standard
        } else {
            wantsExtendedDynamicRangeContent = enabled
        }
        CATransaction.commit()
    }
}

/// The layers of ended playbacks that are still in their window. It stays open until they are gone.
@MainActor
public enum ParkedPictures {
    private static var count = 0
    private static var waiting: [CheckedContinuation<Void, Never>] = []

    static func add() { count += 1 }

    static func remove() {
        count -= 1
        guard count == 0 else { return }
        waiting.forEach { $0.resume() }
        waiting = []
    }

    public static func gone() async {
        if count > 0 { await withCheckedContinuation { waiting.append($0) } }
    }
}
