#if os(macOS)
import AppKit
import AVFoundation
import Observation

/// Picture in picture: the system's PiP window from the private PIP.framework (`PIPViewController`, the one Safari and
/// QuickTime Player use), reached through the Objective-C runtime (no bridging header in SwiftPM). AVKit's public
/// controller mirrors mpv's display layer unscaled on macOS 27, so it is not used. mpv keeps rendering into the same
/// layers: the surface lends them to a view in the PiP window and takes them back when it closes.
@MainActor @Observable
final class PictureInPicture: NSObject {
    private(set) var possible = false
    private(set) var active = false

    @ObservationIgnored private weak var surface: VideoSurface?
    @ObservationIgnored private var controller: NSViewController?
    @ObservationIgnored private var content: NSViewController?
    @ObservationIgnored private var aspectRatio = NSSize(width: 16, height: 9)
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private lazy var delegateObject = PIPDelegate(owner: self)

    /// Play / pause from the window's buttons; the playing state shown there.
    @ObservationIgnored var onPlay: (() -> Void)?
    @ObservationIgnored var onPause: (() -> Void)?
    @ObservationIgnored var isPlaying: () -> Bool = { false }
    /// PiP opened / closed.
    @ObservationIgnored var onActiveChange: ((Bool) -> Void)?

    static let controllerClass: NSViewController.Type? = {
        _ = dlopen("/System/Library/PrivateFrameworks/PIP.framework/PIP", RTLD_LAZY)
        return NSClassFromString("PIPViewController") as? NSViewController.Type
    }()
    static var available: Bool { controllerClass != nil }

    init(surface: VideoSurface) {
        self.surface = surface
        super.init()
    }

    func videoShown(width: Int, height: Int) {
        if width > 0, height > 0 {
            aspectRatio = NSSize(width: width, height: height)
            safeSetValue(NSValue(size: aspectRatio), forKey: "aspectRatio", on: controller)
        }
        possible = Self.available && !stopped
    }

    func playingChanged() {
        safeSetValue(isPlaying(), forKey: "playing", on: controller)
    }

    func toggle() {
        if active {
            if let content, let controller { controller.dismiss(content) }
            ended()
        } else {
            start()
        }
    }

    func stop() {
        stopped = true
        possible = false
        let currentController = controller
        safeSetValue(nil, forKey: "delegate", on: currentController)
        if active, let content, let currentController {
            currentController.dismiss(content)
        }
        ended()
        controller = nil
    }

    fileprivate func ended() {
        guard let content else { return }
        self.content = nil
        active = false
        onActiveChange?(false)
        if !stopped { surface?.takeLayersBack(content.view.layer?.sublayers ?? []) }
    }

    @discardableResult
    private func start() -> Bool {
        guard possible, !active, let cls = Self.controllerClass, let surface, let window = surface.window,
              let layers = surface.lendLayers() else { return false }
        let content = NSViewController()
        content.view = PictureInPictureView(layers: layers, size: surface.bounds.size)
        let controller = controller ?? cls.init()
        safeSetValue(delegateObject, forKey: "delegate", on: controller)
        safeSetValue(NSValue(size: aspectRatio), forKey: "aspectRatio", on: controller)
        safeSetValue(isPlaying(), forKey: "playing", on: controller)
        safeSetValue(window, forKey: "replacementWindow", on: controller)
        safeSetValue(NSValue(rect: surface.frameInWindow), forKey: "replacementRect", on: controller)
        self.controller = controller
        self.content = content
        let selector = NSSelectorFromString("presentViewControllerAsPictureInPicture:")
        guard controller.responds(to: selector) else {
            safeSetValue(nil, forKey: "delegate", on: controller)
            surface.takeLayersBack(layers)
            self.content = nil
            return false
        }
        controller.perform(selector, with: content)
        window.makeKeyAndOrderFront(nil)
        active = true
        onActiveChange?(true)
        return true
    }

    fileprivate func prepareForClose() {
        guard let surface, let window = surface.window, let controller else { return }
        safeSetValue(window, forKey: "replacementWindow", on: controller)
        safeSetValue(NSValue(rect: surface.frameInWindow), forKey: "replacementRect", on: controller)
        NSApp.activate()
        window.deminiaturize(nil)
    }

    private func safeSetValue(_ value: Any?, forKey key: String, on object: NSObject?) {
        guard let object, let first = key.first else { return }
        let setter = "set\(first.uppercased())\(key.dropFirst()):"
        guard object.responds(to: NSSelectorFromString(setter)) else { return }
        object.setValue(value, forKey: key)
    }
}

/// The PIPViewControllerDelegate methods, found by selector.
@MainActor
private final class PIPDelegate: NSObject {
    weak var owner: PictureInPicture?
    init(owner: PictureInPicture) {
        self.owner = owner
        super.init()
        if let proto = objc_getProtocol("PIPViewControllerDelegate") { class_addProtocol(PIPDelegate.self, proto) }
    }

    @objc func pipShouldClose(_ pip: NSViewController) -> Bool {
        owner?.prepareForClose()
        return true
    }
    @objc func pipWillClose(_ pip: NSViewController) { owner?.prepareForClose() }
    @objc func pipDidClose(_ pip: NSViewController) { owner?.ended() }
    @objc func pipActionPlay(_ pip: NSViewController) { owner?.onPlay?() }
    @objc func pipActionPause(_ pip: NSViewController) { owner?.onPause?() }
    @objc func pipActionStop(_ pip: NSViewController) { owner?.onPause?() }
}

/// The PiP window's content: hosts the surface's layers at the view's size.
private final class PictureInPictureView: NSView {
    init(layers: [CALayer], size: NSSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layers.forEach { layer?.addSublayer($0) }
        CATransaction.commit()
        sizeLayers()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let superview else { return }
        autoresizingMask = [.width, .height]
        frame = superview.bounds
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        sizeLayers()
    }

    override func layout() {
        super.layout()
        sizeLayers()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        sizeLayers()
    }

    private func sizeLayers() {
        guard let layers = layer?.sublayers, bounds.width > 0, bounds.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for case let display as AVSampleBufferDisplayLayer in layers { display.place(in: bounds, scale: scale) }
        CATransaction.commit()
    }
}
#endif
