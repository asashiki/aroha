import ArohaCore
import ArohaPlayer
import QuartzCore
import SwiftUI
#if os(macOS)
import AppKit
typealias DanmakuViewBase = NSView
private typealias PlatformFont = NSFont
private typealias PlatformColor = NSColor
#else
import UIKit
typealias DanmakuViewBase = UIView
private typealias PlatformFont = UIFont
private typealias PlatformColor = UIColor
#endif

/// The danmaku layer over the picture (v1 `ArohaDanmakuLayer`): Core Animation text layers moved by a display link,
/// following an interpolated playback clock. Never takes clicks or touches.
public struct DanmakuLayer {
    public init() {}
}

#if os(macOS)
extension DanmakuLayer: NSViewRepresentable {
    public func makeNSView(context: Context) -> NSView { DanmakuView() }
    public func updateNSView(_ view: NSView, context: Context) {}
}
#else
extension DanmakuLayer: UIViewRepresentable {
    public func makeUIView(context: Context) -> UIView { DanmakuView() }
    public func updateUIView(_ view: UIView, context: Context) {}
}
#endif

/// `PlayerModel.position` as last reported, carried forward smoothly by wall time and speed while playing.
@MainActor
struct DanmakuClock {
    private var rawPosition = -1.0
    private var anchorPosition = 0.0
    private var anchorTime = 0.0
    private var wasPlaying = false

    mutating func now(_ player: PlayerModel) -> (position: Double, live: Bool) {
        let t = CACurrentMediaTime()
        let p = player.position
        let live: Bool
        switch player.phase {
        case .playing, .paused, .buffering: live = player.isActive
        default: live = false
        }
        let playing = live && !player.isPaused && player.phase == .playing
        // Reset anchor both on fresh engine ticks and immediately on unpause so paused wall time never jumps forward.
        if p != rawPosition || (playing && !wasPlaying) {
            rawPosition = p
            anchorPosition = p
            anchorTime = t
        }
        wasPlaying = playing
        guard playing else { return (anchorPosition, live) }
        // The engine reports a few times a second; never run further ahead than that.
        let ahead = min(max(0, t - anchorTime), 1.2) * max(player.playbackRate, 0.01)
        return (anchorPosition + ahead, live)
    }
}

@MainActor
final class DanmakuView: DanmakuViewBase {
    private struct Live { let layer: CATextLayer; let comment: DanmakuComment; let width: CGFloat; let lane: Int }

    private var link: CADisplayLink?
    private var live: [Live] = []
    private var cursor = 0
    private var lastPosition = -1.0
    private var scrollFree: [Double] = []
    private var topFree: [Double] = []
    private var bottomFree: [Double] = []
    private var lastSize = CGSize.zero
    private var lastReset = -1
    private var pool: [CATextLayer] = []
    private var clock = DanmakuClock()
    private var snap = DanmakuStore.Snapshot()
    private var snapVersion = -1

    private var root: CALayer? { layer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        #if os(macOS)
        wantsLayer = true
        #else
        isUserInteractionEnabled = false
        #endif
        root?.masksToBounds = true
    }

    required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    private var scale: CGFloat { window?.backingScaleFactor ?? 2 }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        moved(displayLink(target: self, selector: #selector(step)), rate: window?.screen?.maximumFramesPerSecond ?? NSScreen.main?.maximumFramesPerSecond)
        if window == nil {
            PlayerModel.shared.danmakuSnapshotProvider = nil
        } else {
            PlayerModel.shared.danmakuSnapshotProvider = { [weak self] in self?.snapshot() }
        }
    }
    #else
    private var scale: CGFloat { window?.screen.scale ?? 2 }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        moved(CADisplayLink(target: self, selector: #selector(step)), rate: window?.screen.maximumFramesPerSecond)
    }
    #endif

    /// `new` runs while the view is in a window, and holds on to the view.
    private func moved(_ new: CADisplayLink, rate: Int?) {
        link?.invalidate()
        link = nil
        guard window != nil else {
            new.invalidate()
            return clear()
        }
        let maxFps = Float(rate ?? 120)
        new.preferredFrameRateRange = CAFrameRateRange(minimum: min(60, maxFps), maximum: max(60, maxFps), preferred: max(60, maxFps))
        new.add(to: .main, forMode: .common)
        link = new
    }

    #if os(macOS)
    /// Renders active danmaku layers into a transparent Retina `CGImage` for optional screenshot compositing.
    func snapshot() -> CGImage? {
        guard snap.enabled, !live.isEmpty, let rootLayer = layer,
              bounds.width > 10, bounds.height > 10 else { return nil }
        let scale = max(scale, 1)
        let pxW = Int((bounds.width * scale).rounded())
        let pxH = Int((bounds.height * scale).rounded())
        guard pxW > 0, pxH > 0,
              let ctx = CGContext(
                  data: nil,
                  width: pxW,
                  height: pxH,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        rootLayer.render(in: ctx)
        return ctx.makeImage()
    }
    #endif

    private func clear() {
        for l in live { recycle(l.layer) }
        live = []
        cursor = 0
        lastPosition = -1
        scrollFree = []
        topFree = []
        bottomFree = []
    }

    private func recycle(_ layer: CATextLayer) {
        layer.isHidden = true
        if pool.count < 300 { pool.append(layer) } else { layer.removeFromSuperlayer() }
    }

    private func makeLayer() -> CATextLayer {
        if let l = pool.popLast() { l.isHidden = false; return l }
        let l = CATextLayer()
        l.contentsScale = scale
        l.shadowColor = PlatformColor.black.cgColor
        l.shadowOpacity = 0.9
        l.shadowRadius = 1.2
        l.shadowOffset = .zero
        l.actions = ["position": NSNull(), "bounds": NSNull(), "contents": NSNull(), "hidden": NSNull(), "opacity": NSNull()]
        root?.addSublayer(l)
        return l
    }

    @objc private func step() {
        let dm = DanmakuStore.shared
        let version = ModuleSettings.shared.version
        if version != snapVersion { snapVersion = version; snap = dm.snapshot() }
        let size = bounds.size
        let (position, isLive) = clock.now(PlayerModel.shared)
        guard snap.enabled, !dm.comments.isEmpty, size.width > 10, isLive else {
            if !live.isEmpty { clear() }
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let now = position - dm.offset
        let fontSize = max(14, min(36, size.height / 32 * snap.scale))
        let lineH = fontSize * 1.3
        // Avoiding subtitles: the band under 80 % of the height stays free.
        let area = snap.avoidSubtitles ? min(snap.area, 0.8) : snap.area
        let lanes = max(1, Int(size.height * area / lineH))
        if size != lastSize || dm.resetToken != lastReset || abs(now - lastPosition) > 1.5 || lanes != scrollFree.count {
            // Resized, new list or a seek: start over from here.
            clear()
            lastSize = size
            lastReset = dm.resetToken
            scrollFree = Array(repeating: -1e9, count: lanes)
            topFree = Array(repeating: -1e9, count: lanes)
            bottomFree = Array(repeating: -1e9, count: max(1, lanes / 2))
            cursor = dm.comments.firstIndex { $0.time >= now - 0.2 } ?? dm.comments.count
        }
        lastPosition = now
        let speed = (size.width + 200) / snap.duration
        root?.opacity = Float(snap.opacity)

        // Spawn what is due.
        let comments = dm.comments
        while cursor < comments.count, comments[cursor].time <= now {
            let c = comments[cursor]
            cursor += 1
            if now - c.time > 1 { continue }
            if snap.isFiltered(c) { continue }
            if snap.density < 0.999, Double(abs(c.id &* 2654435761) % 1000) / 1000 >= snap.density { continue }
            spawn(c, now: now, fontSize: fontSize, lineH: lineH, speed: speed, size: size)
        }

        // Move or retire.
        var keep: [Live] = []
        keep.reserveCapacity(live.count)
        for l in live {
            if snap.isFiltered(l.comment) { recycle(l.layer); continue }
            let age = now - l.comment.time
            switch l.comment.mode {
            case 4, 5:
                if age > 4 || age < -0.5 { recycle(l.layer); continue }
            default:
                let x = size.width - CGFloat(age) * speed
                if x + l.width < 0 || age < -0.5 { recycle(l.layer); continue }
                l.layer.position = CGPoint(x: x + l.width / 2, y: l.layer.position.y)
            }
            keep.append(l)
        }
        live = keep
    }

    private func spawn(_ c: DanmakuComment, now: Double, fontSize: CGFloat, lineH: CGFloat, speed: CGFloat, size: CGSize) {
        let font = PlatformFont.systemFont(ofSize: fontSize, weight: .semibold)
        let attr = NSAttributedString(string: c.text, attributes: [
            .font: font,
            .foregroundColor: PlatformColor(red: CGFloat((c.color >> 16) & 0xFF) / 255, green: CGFloat((c.color >> 8) & 0xFF) / 255,
                                      blue: CGFloat(c.color & 0xFF) / 255, alpha: 1),
        ])
        let width = ceil(attr.size().width) + 4
        /// From the bottom up, as a Mac counts.
        let y: CGFloat
        let lane: Int
        // Bottom comments sit above the subtitle band when avoiding subtitles, else near the bottom edge.
        let bottomBase = snap.avoidSubtitles ? size.height * 0.2 : lineH * 0.5
        func scrollRow(_ y: CGFloat) -> Int? {
            let j = Int((size.height - 4 - y) / lineH)
            return scrollFree.indices.contains(j) ? j : nil
        }
        func rowClear(_ j: Int?) -> Bool {
            guard let j else { return true }
            let mid = size.width / 2 - width / 2
            return !live.contains { $0.lane == j && $0.comment.mode != 4 && $0.comment.mode != 5
                && size.width - CGFloat(now - $0.comment.time) * speed + $0.width > mid }
        }
        switch c.mode {
        case 5:
            guard let i = topFree.indices.first(where: { i in
                topFree[i] <= c.time && rowClear(scrollRow(size.height - (CGFloat(i) + 0.5) * lineH - 4))
            }) else { return }
            topFree[i] = c.time + 4
            lane = i
            y = size.height - (CGFloat(i) + 0.5) * lineH - 4
            if let j = scrollRow(y) { scrollFree[j] = max(scrollFree[j], c.time + 4) }
        case 4:
            guard let i = bottomFree.indices.first(where: { i in
                bottomFree[i] <= c.time && rowClear(scrollRow((CGFloat(i) + 0.5) * lineH + bottomBase))
            }) else { return }
            bottomFree[i] = c.time + 4
            lane = -1 - i
            y = (CGFloat(i) + 0.5) * lineH + bottomBase
            if let j = scrollRow(y) { scrollFree[j] = max(scrollFree[j], c.time + 4) }
        default:
            // A lane is free once the comment before has fully entered, with a gap.
            guard let i = scrollFree.indices.first(where: { scrollFree[$0] <= c.time }) else { return }
            scrollFree[i] = c.time + Double((width + fontSize) / speed)
            lane = i
            y = size.height - (CGFloat(i) + 0.5) * lineH - 4
        }
        let l = makeLayer()
        l.string = attr
        l.bounds = CGRect(x: 0, y: 0, width: width, height: lineH)
        let x: CGFloat = (c.mode == 4 || c.mode == 5) ? size.width / 2 : size.width - CGFloat(now - c.time) * speed + width / 2
        #if os(macOS)
        l.position = CGPoint(x: x, y: y)
        #else
        l.position = CGPoint(x: x, y: size.height - y)
        #endif
        live.append(Live(layer: l, comment: c, width: width, lane: lane))
    }
}
