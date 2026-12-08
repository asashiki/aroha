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

    /// EDR lets the layer show HDR frames above SDR white; off, the system tone-maps them to SDR.
    func showExtendedDynamicRange(_ enabled: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if #available(macOS 26.0, *) {
            preferredDynamicRange = enabled ? .high : .standard
        } else {
            wantsExtendedDynamicRangeContent = enabled
        }
        CATransaction.commit()
    }
}
