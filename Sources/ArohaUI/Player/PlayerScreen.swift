import SwiftUI
import AppKit
import CoreGraphics
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// CONTRACT: the full-window player (video + plugin overlays + controls + menus). RootView shows it over everything
/// while `PlayerModel.shared.isActive`.
///
/// Layers, bottom to top: video, plugin overlays `.belowControls`, transparent video click layer (single-click pause
/// with debounced double-click fullscreen + right-click context menu), buffering / error / ended states, plugin `.hud`
/// overlays, the debug HUD and OSD, the controls (fade after 2.5 s without mouse movement, the cursor hides with
/// them), skip / next pills, plugin `.top` overlays, screenshot preview card, and shutter flash.
public struct PlayerScreen: View {
    public init() {}

    /// Show the full-window player: something plays and it isn't audio-only (music gets `MiniPlayerBar`).
    @MainActor public static var shouldPresentFullScreen: Bool {
        PlayerModel.shared.isActive && !PlayerModel.shared.isAudioOnly
    }

    /// Show `MiniPlayerBar`: audio plays.
    @MainActor public static var shouldPresentMiniPlayer: Bool {
        PlayerModel.shared.isActive && PlayerModel.shared.isAudioOnly
    }

    /// App-level lifecycle helpers so `AppDelegate` does not need a direct `ArohaPlayer` target dependency.
    @MainActor public static var isPlaybackActive: Bool { PlayerModel.shared.isActive }
    @MainActor public static func stopPlayback() { PlayerModel.shared.stop() }
    @MainActor public static func flushPlaybackReports(timeout: Duration = .seconds(2)) async {
        await PlayerModel.shared.flushViewingHistory()
        await PlaybackLauncher.shared.flushReports(timeout: timeout)
    }

    @State private var chrome = PlayerChrome()

    public var body: some View {
        let model = PlayerModel.shared
        let host = PluginHost.shared
        ZStack {
            Color.black
            PlayerVideoView()
            overlays(host, .belowControls, model)
            // Explicit click layer strictly BELOW chrome and interactive overlays so buttons/HUDs always win clicks.
            PlayerVideoClickLayer(
                onSingleClick: {
                    guard [.playing, .paused, .buffering].contains(model.phase) else { return }
                    model.togglePause()
                    chrome.activity()
                },
                onDoubleClick: {
                    chrome.toggleFullscreen()
                    chrome.activity()
                },
                onMouseMove: {
                    chrome.checkPointerMoved()
                }
            )
            .contextMenu { PlayerContextMenu(model: model, chrome: chrome) }
            PlayerStateLayer(model: model)
            overlays(host, .hud, model)
            if chrome.showStats { PlayerStatsHUD(model: model).transition(.opacity) }
            PlayerOSD(model: model)
            PlayerChromeLayer(model: model, chrome: chrome)
            overlays(host, .top, model)
            PlayerScreenshotToast(chrome: chrome)
            if chrome.screenshotFlash {
                Color.white.opacity(0.68)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea(.all)
        .background(PlayerWindowBridge(chrome: chrome, controlsVisible: chrome.controlsVisible))
        .onAppear { chrome.start() }
        .onDisappear {
            PlayerModel.shared.setControlsOverlayVisible(false)
            chrome.stop()
        }
        .onChange(of: chrome.controlsObscureSubtitles, initial: true) { _, visible in
            PlayerModel.shared.setControlsOverlayVisible(visible, windowHeight: chrome.windowHeight)
        }
        .onChange(of: chrome.windowHeight) { _, height in
            if chrome.controlsObscureSubtitles {
                PlayerModel.shared.setControlsOverlayVisible(true, windowHeight: height)
            }
        }
        .onChange(of: model.phase) { old, new in
            if new == .loading { chrome.dismissScreenshot() }
            // A seek can briefly buffer. A transport event isn't a request for controls.
            if new == .paused || (old == .paused && new == .playing) { chrome.activity() }
            if case .failed = new { chrome.activity() }
        }
        .onChange(of: chrome.controlsVisible, initial: true) { _, visible in model.controlsVisible = visible }
        .onChange(of: model.controlHolds) { old, new in
            if !new.isSubset(of: old) { chrome.activity() }
        }
        .animation(.easeInOut(duration: 0.25), value: chrome.controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: chrome.showStats)
        .animation(.easeOut(duration: 0.15), value: chrome.screenshotFlash)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func overlays(_ host: PluginHost, _ layer: PlayerOverlay.Layer, _ model: PlayerModel) -> some View {
        ForEach(host.playerOverlays.filter { $0.layer == layer }) { overlay in
            overlay.content(model)
                .allowsHitTesting(overlay.interactive)
        }
    }
}

// MARK: - Chrome state

/// The player window's UI state: controls visibility, cursor, full screen, keys, screenshot toast.
@MainActor @Observable
final class PlayerChrome {
    var controlsVisible = true
    /// Keep the slider's popover anchor mounted while previewing the true subtitle baseline.
    var isPositionPreviewing = false
    var controlsObscureSubtitles: Bool { controlsVisible && !isPositionPreviewing }
    var isFullscreen = false
    var showStats = false
    var screenshot: ScreenshotItem?
    var screenshotFlash = false
    var isEditingScreenshot = false
    @ObservationIgnored private var latestShot: UUID?
    var windowHeight: CGFloat = 0

    @ObservationIgnored private var hoveredRegions: Set<String> = []
    @ObservationIgnored private var openPopovers: Set<String> = []
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var lastActivity = ContinuousClock.now
    @ObservationIgnored private var lastMouseLocation: NSPoint = NSEvent.mouseLocation
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var mouseMonitor: Any?
    @ObservationIgnored private var dismissedIdlePanels = false

    static let hideDelay: TimeInterval = 2.5
    static let dismissIdlePopovers = Notification.Name("aroha.player.dismissIdlePopovers")
    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 2, 3]

    var model: PlayerModel { .shared }
    var isHoveringChrome: Bool { !hoveredRegions.isEmpty }
    var isPopoverOpen: Bool { !openPopovers.isEmpty }

    func setHovering(_ region: String, _ hovering: Bool) {
        if hovering {
            hoveredRegions.insert(region)
        } else {
            hoveredRegions.remove(region)
        }
    }

    func setPopover(_ id: String, _ open: Bool) {
        if open {
            openPopovers.insert(id)
            activity()
        } else {
            openPopovers.remove(id)
        }
    }

    func clearHover() {
        hoveredRegions.removeAll()
    }

    func activity() {
        lastActivity = .now
        dismissedIdlePanels = false
        if !controlsVisible {
            controlsVisible = true
            NSCursor.setHiddenUntilMouseMoves(false)
        }
    }

    func checkPointerMoved() {
        guard let window, model.isActive, window.isVisible, window.isMainWindow || window.isKeyWindow else { return }
        let loc = NSEvent.mouseLocation
        guard window.frame.contains(loc) else { return }
        if hypot(Double(loc.x - lastMouseLocation.x), Double(loc.y - lastMouseLocation.y)) > 1.5 {
            lastMouseLocation = loc
            activity()
        }
    }

    func start() {
        lastMouseLocation = NSEvent.mouseLocation
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false } ? nil : event
        }
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .leftMouseUp, .scrollWheel]) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, let window = self.window else { return }
                if (self.isPopoverOpen || self.model.controlsHeld) && (window.isMainWindow || window.isKeyWindow) {
                    // A popover has its own window. Count scrolling and drag end even if
                    // neither event moves the pointer inside the video window.
                    self.activity()
                } else if event.type == .mouseMoved || event.type == .leftMouseDragged {
                    self.checkPointerMoved()
                } else if event.type != .scrollWheel, self.controlsVisible, event.window === window {
                    self.activity()
                }
            }
            return event
        }
        activity()
    }

    func stop() {
        dismissScreenshot()
        timer?.invalidate()
        timer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        mouseMonitor = nil
        hoveredRegions.removeAll()
        openPopovers.removeAll()
        NSCursor.setHiddenUntilMouseMoves(false)
    }

    private func tick() {
        checkPointerMoved()
        guard controlsVisible else { return }
        let hasPanel = isPopoverOpen || model.controlsHeld
        // A stationary pointer over a button is idle. An unfinished drag or text edit is not.
        if let window, window.isMainWindow || window.isKeyWindow,
           NSEvent.pressedMouseButtons & 1 != 0 || (hasPanel && NSApp.keyWindow?.firstResponder is NSText) {
            activity()
            return
        }
        guard lastActivity.duration(to: .now) >= .seconds(Self.hideDelay) else { return }
        if hasPanel && !dismissedIdlePanels {
            dismissedIdlePanels = true
            NotificationCenter.default.post(name: Self.dismissIdlePopovers, object: nil)
            return // Allow the popover to close before removing its anchor.
        }
        if model.phase == .paused || isPositionPreviewing { return }
        if case .failed = model.phase { return }
        controlsVisible = false
        hoveredRegions.removeAll()
        lastMouseLocation = NSEvent.mouseLocation
        if let window, window.isKeyWindow,
           window.contentView.map({ $0.bounds.contains($0.convert(window.mouseLocationOutsideOfEventStream, from: nil)) }) == true {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    func toggleFullscreen() {
        guard let window else { return }
        window.toggleFullScreen(nil)
    }

    func close() {
        model.stop()
    }

    func dismissScreenshot() {
        latestShot = nil
        screenshot = nil
        isEditingScreenshot = false
        screenshotFlash = false
    }

    func takeScreenshot() {
        guard model.isActive, model.phase != .loading else { return }
        dismissScreenshot()
        let id = UUID()
        latestShot = id
        let options = ScreenshotOptions()
        let fileURL = model.nextScreenshotURL()
        let request = model.request
        let stamp = ScreenshotStamp(title: request?.item?.seriesTitle ?? request?.title ?? "",
                                    episode: request?.item?.episodeLabel, time: PlayerFormat.time(model.position))
        let danmakuImage = model.danmakuSnapshotProvider?()
        screenshotFlash = true
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            if self?.latestShot == id { self?.screenshotFlash = false }
        }
        Task { @MainActor [weak self] in
            guard let self, request == model.request else { return }
            guard let frame = await model.captureScreenshotFrame(includeSubtitles: options.subtitles) else {
                if latestShot == id { model.osdMessage = "截图失败" }
                return
            }
            let shot = ScreenshotItem(id: id, fileURL: fileURL, frame: frame, danmaku: danmakuImage,
                                      stamp: stamp, options: options, rendered: frame.video)
            // Even in a burst, save every shot, but only surface the latest preview.
            let saved = await shot.saved(replacing: false)
            guard latestShot == id, request == model.request else { return }
            guard let saved else { model.osdMessage = "截图保存失败"; return }
            screenshot = saved
        }
    }

    func editScreenshot(_ key: WritableKeyPath<ScreenshotOptions, Bool>) {
        guard var item = screenshot, !isEditingScreenshot else { return }
        isEditingScreenshot = true
        item.options[keyPath: key].toggle()
        Task { @MainActor [weak self] in
            let saved = await item.saved(replacing: true)
            guard let self, self.latestShot == item.id else { return }
            self.isEditingScreenshot = false
            guard let saved else { self.model.osdMessage = "无法更新截图，已保留原图"; return }
            self.screenshot = saved
            saved.options.persist(key)
        }
    }

    // MARK: Keys

    /// Returns true when the key was handled.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, model.isActive, window.attachedSheet == nil,
              !(window.firstResponder is NSText),
              (window.firstResponder as? NSTextInputClient)?.hasMarkedText() != true else { return false }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if ScreenshotShortcut.matches(chars, modifiers: mods) {
            if !event.isARepeat { takeScreenshot() }
            return true
        }
        if mods.contains(.command) || mods.contains(.control) || mods.contains(.option) { return false }
        let shift = mods.contains(.shift)
        switch event.keyCode {
        case 49: model.togglePause(); return true
        case 123: seek(-(shift ? model.seekLongSeconds : model.seekShortSeconds)); return true
        case 124: seek(shift ? model.seekLongSeconds : model.seekShortSeconds); return true
        case 126: changeVolume(+5); return true
        case 125: changeVolume(-5); return true
        case 53:
            // The repeat of an escape that just closed a text field must not close the film too.
            if event.isARepeat { return true }
            if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { close() }
            return true
        case 36, 76:
            // The error card's default button gets return.
            if case .failed = model.phase { return false }
            guard mods.isEmpty, let returnKey = model.returnKey else { return false }
            return event.isARepeat || returnKey()
        default: break
        }
        switch chars {
        case "f": toggleFullscreen(); activity()
        case "m":
            let nextMuted = !model.isMuted
            model.toggleMute()
            model.osdMessage = nextMuted ? "静音" : "取消静音"
        case "[": stepSpeed(-1)
        case "]": stepSpeed(+1)
        case "s" where shift: if !event.isARepeat { model.cycleSubtitle() }
        case "a": model.cycleAudio()
        case "i": showStats.toggle()
        default: return false
        }
        return true
    }

    func seek(_ seconds: Double) {
        model.seek(by: seconds)
        model.osdMessage = seconds > 0 ? "快进 \(Int(seconds)) 秒" : "快退 \(Int(-seconds)) 秒"
    }

    func changeVolume(_ delta: Double) {
        let base = model.isMuted ? 0 : model.volume
        let v = min(max((base + delta).rounded(), 0), 100)
        if model.isMuted, v > 0 { model.toggleMute() }
        model.setVolume(v)
        model.osdMessage = "音量 \(Int(v))%"
    }

    func stepSpeed(_ direction: Int) {
        let current = Self.speeds.enumerated().min { abs($0.element - model.speed) < abs($1.element - model.speed) }?.offset ?? 2
        let next = Self.speeds[min(max(current + direction, 0), Self.speeds.count - 1)]
        model.setSpeed(next)
        model.osdMessage = "速度 \(PlayerFormat.speed(next))"
    }
}

/// A persistent single-letter shortcut plus the original ⇧⌘S chord.
@MainActor
enum ScreenshotShortcut {
    static let defaultKey = "S"
    // Audio, compare, full screen, playback info and mute are always reserved.
    static let keys = "BDEGHJKLNOPQRSTUVWXYZ".map(String.init)

    static func pluginKeys() -> Set<String> {
        var reserved = Set<String>()
        func collect(_ items: [PluginMenuItem]) {
            for item in items {
                if item.modifiers.isEmpty, let key = item.shortcut {
                    reserved.insert(String(key.character).uppercased())
                }
                if case .submenu(let nested) = item.kind { collect(nested) }
            }
        }
        collect(PluginHost.shared.menuItems(.moreMenu, player: .shared))
        collect(PluginHost.shared.menuItems(.contextMenu, player: .shared))
        return reserved
    }

    static func effective(_ stored: String) -> String? {
        guard !stored.isEmpty else { return nil }
        let key = keys.contains(stored) ? stored : defaultKey
        return pluginKeys().contains(key) ? nil : key
    }

    static func matches(_ chars: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        if modifiers == [.command, .shift] { return chars == "s" }
        guard modifiers.isEmpty, !chars.isEmpty else { return false }
        let stored = Settings.string(.screenshotShortcut, default: defaultKey)
        let key = keys.contains(stored) || stored.isEmpty ? stored : defaultKey
        return chars.uppercased() == key && effective(key) != nil
    }
}

// MARK: - Video click surface (below chrome & interactive overlays)

/// Transparent AppKit click target placed strictly below controls and interactive overlays:
/// handles debounced single-click play/pause and double-click fullscreen without stealing clicks from UI controls.
private struct PlayerVideoClickLayer: NSViewRepresentable {
    let onSingleClick: @MainActor () -> Void
    let onDoubleClick: @MainActor () -> Void
    let onMouseMove: @MainActor () -> Void

    func makeNSView(context: Context) -> ClickView {
        let view = ClickView()
        view.onSingleClick = onSingleClick
        view.onDoubleClick = onDoubleClick
        view.onMouseMove = onMouseMove
        return view
    }

    func updateNSView(_ view: ClickView, context: Context) {
        view.onSingleClick = onSingleClick
        view.onDoubleClick = onDoubleClick
        view.onMouseMove = onMouseMove
    }

    static func dismantleNSView(_ view: ClickView, coordinator: ()) {
        view.cancelPending()
    }

    final class ClickView: NSView {
        var onSingleClick: (@MainActor () -> Void)?
        var onDoubleClick: (@MainActor () -> Void)?
        var onMouseMove: (@MainActor () -> Void)?
        private var pendingSingle: DispatchWorkItem?

        override var acceptsFirstResponder: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if trackingAreas.isEmpty {
                let options: NSTrackingArea.Options = [.mouseMoved, .activeAlways, .inVisibleRect]
                addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
            }
        }

        override func mouseMoved(with event: NSEvent) {
            onMouseMove?()
        }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { cancelPending() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func mouseDown(with event: NSEvent) {
            guard event.type == .leftMouseDown else {
                super.mouseDown(with: event)
                return
            }
            if event.clickCount >= 2 {
                cancelPending()
                onDoubleClick?()
                return
            }
            if event.clickCount == 1 {
                cancelPending()
                let delay = min(max(NSEvent.doubleClickInterval, 0.16), 0.24)
                let work = DispatchWorkItem { [weak self] in
                    MainActor.assumeIsolated { self?.onSingleClick?() }
                }
                pendingSingle = work
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }

        func cancelPending() {
            pendingSingle?.cancel()
            pendingSingle = nil
        }
    }
}

// MARK: - Window bridge (NSTrackingArea, close-button interception, traffic light hiding, scroll wheel)

/// Hit-test transparent AppKit bridge hosted behind `PlayerScreen`:
/// - `NSTrackingArea` with `.mouseMoved` + `.activeAlways` wakes controls even while cursor is hidden.
/// - Intercepts the window's red close button so clicking it closes the player back to Home instead of quitting.
/// - Sets `button.isHidden = !visible` on traffic lights so hidden buttons never steal clicks.
/// - Passes clicks through collapsed `NSToolbarFullScreenWindow` in full screen.
/// - Handles vertical scroll-wheel volume and horizontal/Shift/Option scroll-wheel seek over the video.
private struct PlayerWindowBridge: NSViewRepresentable {
    let chrome: PlayerChrome
    let controlsVisible: Bool

    func makeNSView(context: Context) -> BridgeView {
        let view = BridgeView()
        view.chrome = chrome
        view.controlsVisible = controlsVisible
        return view
    }

    func updateNSView(_ view: BridgeView, context: Context) {
        view.chrome = chrome
        view.controlsVisible = controlsVisible
        view.enforceCinemaWindowStyle()
    }

    static func dismantleNSView(_ view: BridgeView, coordinator: ()) {
        view.restore()
    }

    final class BridgeView: NSView {
        weak var chrome: PlayerChrome?
        var controlsVisible = true {
            didSet { if controlsVisible != oldValue { updateTitleBarButtons() } }
        }

        private static let buttonKinds: [NSWindow.ButtonType] = [.closeButton, .miniaturizeButton, .zoomButton]

        private struct SavedCloseAction {
            weak var target: AnyObject?
            let action: Selector?
        }

        private weak var attachedWindow: NSWindow?
        private var titleBarButtons: [NSButton] = []
        private weak var interceptedCloseButton: NSButton?
        private var savedCloseAction: SavedCloseAction?
        private var savedAcceptsMouseMovedEvents: Bool?
        private var titleVisibilityObs: NSKeyValueObservation?
        private var titlebarTransparentObs: NSKeyValueObservation?
        private var observers: [NSObjectProtocol] = []
        private var titleBarWindows: [NSWindow] = []
        private var titleBarWindowMoves: [NSObjectProtocol] = []
        private var titleBarWindowFades: [NSKeyValueObservation] = []
        private var scrollMonitor: Any?
        private var volumeAccumulator: Double = 0
        private var seekAccumulator: Double = 0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if trackingAreas.isEmpty {
                let options: NSTrackingArea.Options = [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect]
                addTrackingArea(NSTrackingArea(rect: .zero, options: options, owner: self, userInfo: nil))
            }
            if let window {
                attach(window)
            } else {
                restore()
            }
        }

        override func mouseEntered(with event: NSEvent) {
            chrome?.activity()
        }

        override func mouseMoved(with event: NSEvent) {
            chrome?.checkPointerMoved()
        }

        override func mouseExited(with event: NSEvent) {
            guard let window = attachedWindow else { return }
            let location = NSEvent.mouseLocation
            if !NSMouseInRect(location, window.frame, false) {
                chrome?.clearHover()
            }
        }

        private func attach(_ window: NSWindow) {
            guard attachedWindow !== window else { return }
            restore()
            attachedWindow = window
            chrome?.window = window
            chrome?.isFullscreen = window.styleMask.contains(.fullScreen)
            chrome?.windowHeight = window.contentView?.bounds.height ?? window.frame.height
            savedAcceptsMouseMovedEvents = window.acceptsMouseMovedEvents
            window.acceptsMouseMovedEvents = true
            enforceCinemaWindowStyle()

            // SwiftUI can reset titleVisibility / titlebarAppearsTransparent when hiding the toolbar;
            // re-assert immediately so no opaque grey titlebar strip ever appears above the video.
            titleVisibilityObs = window.observe(\.titleVisibility) { [weak self] win, _ in
                MainActor.assumeIsolated {
                    guard self?.attachedWindow === win, win.titleVisibility != .hidden else { return }
                    win.titleVisibility = .hidden
                }
            }
            titlebarTransparentObs = window.observe(\.titlebarAppearsTransparent) { [weak self] win, _ in
                MainActor.assumeIsolated {
                    guard self?.attachedWindow === win, !win.titlebarAppearsTransparent else { return }
                    win.titlebarAppearsTransparent = true
                }
            }

            titleBarButtons = Self.buttonKinds.compactMap { window.standardWindowButton($0) }
            interceptCloseButton(window.standardWindowButton(.closeButton))

            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.chrome?.isFullscreen = true
                        self.passClicksUnderTitleBar()
                        self.updateTitleBarButtons()
                    }
                },
                center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let win = self.attachedWindow else { return }
                        self.chrome?.isFullscreen = false
                        self.releaseTitleBarWindows()
                        self.titleBarButtons = Self.buttonKinds.compactMap { win.standardWindowButton($0) }
                        self.interceptCloseButton(win.standardWindowButton(.closeButton))
                        self.updateTitleBarButtons()
                    }
                },
                center.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let win = self.attachedWindow else { return }
                        self.chrome?.windowHeight = win.contentView?.bounds.height ?? win.frame.height
                        self.updateTitleBarButtons()
                    }
                },
            ]

            if window.styleMask.contains(.fullScreen) {
                passClicksUnderTitleBar()
            }
            updateTitleBarButtons()
            installScrollMonitor()
        }

        func enforceCinemaWindowStyle() {
            guard let window = attachedWindow else { return }
            if !window.acceptsMouseMovedEvents {
                window.acceptsMouseMovedEvents = true
            }
            if !window.styleMask.contains(.fullSizeContentView) {
                window.styleMask.insert(.fullSizeContentView)
            }
            if !window.titlebarAppearsTransparent {
                window.titlebarAppearsTransparent = true
            }
            if window.titleVisibility != .hidden {
                window.titleVisibility = .hidden
            }
            // WindowConfigurator owns toolbar visibility and the pre-playback window frame.
        }

        func restore() {
            if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
            scrollMonitor = nil
            titleVisibilityObs = nil
            titlebarTransparentObs = nil
            restoreCloseButton()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            releaseTitleBarWindows()
            for button in titleBarButtons {
                button.isHidden = false
                button.alphaValue = 1
            }
            if let window = attachedWindow {
                if let savedAcceptsMouseMovedEvents {
                    window.acceptsMouseMovedEvents = savedAcceptsMouseMovedEvents
                }
            }
            savedAcceptsMouseMovedEvents = nil
            titleBarButtons = []
            attachedWindow = nil
        }

        private func updateTitleBarButtons() {
            guard let window = attachedWindow else { return }
            // AppKit presents the native fullscreen title bar when the pointer reaches the top.
            let hidden = !controlsVisible && !window.styleMask.contains(.fullScreen)
            titleBarButtons = Self.buttonKinds.compactMap { window.standardWindowButton($0) }
            for button in titleBarButtons {
                if button.isHidden != hidden { button.isHidden = hidden }
                if button.alphaValue != 1 { button.alphaValue = 1 }
            }
            if let close = window.standardWindowButton(.closeButton) {
                interceptCloseButton(close)
            }
        }

        private func interceptCloseButton(_ button: NSButton?) {
            guard let button else { return }
            if interceptedCloseButton !== button {
                restoreCloseButton()
                interceptedCloseButton = button
                savedCloseAction = SavedCloseAction(target: button.target, action: button.action)
            }
            button.target = self
            button.action = #selector(handleCloseButton(_:))
        }

        private func restoreCloseButton() {
            if let button = interceptedCloseButton, let saved = savedCloseAction {
                button.target = saved.target
                button.action = saved.action
            }
            interceptedCloseButton = nil
            savedCloseAction = nil
        }

        @objc private func handleCloseButton(_ sender: Any?) {
            chrome?.close()
        }

        // MARK: Fullscreen toolbar window passthrough

        private func passClicksUnderTitleBar() {
            guard let kind = NSClassFromString("NSToolbarFullScreenWindow") else { return }
            let center = NotificationCenter.default
            for titleBar in NSApp.windows where titleBar.isKind(of: kind) && !titleBarWindows.contains(titleBar) {
                titleBarWindows.append(titleBar)
                titleBarWindowMoves.append(center.addObserver(forName: NSWindow.didMoveNotification, object: titleBar, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.updateTitleBarWindows() }
                })
                titleBarWindowFades.append(titleBar.observe(\.alphaValue) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.updateTitleBarWindows() }
                })
            }
            updateTitleBarWindows()
        }

        private func updateTitleBarWindows() {
            guard let window = attachedWindow else { return }
            for titleBar in titleBarWindows {
                let down = titleBar.alphaValue > 0.05 && titleBar.frame.minY < window.frame.maxY - 2
                if titleBar.ignoresMouseEvents == down { titleBar.ignoresMouseEvents = !down }
            }
        }

        private func releaseTitleBarWindows() {
            titleBarWindowMoves.forEach(NotificationCenter.default.removeObserver)
            titleBarWindowMoves = []
            titleBarWindowFades = []
            titleBarWindows.forEach { $0.ignoresMouseEvents = false }
            titleBarWindows = []
        }

        // MARK: Scroll wheel (volume / seek)

        private func installScrollMonitor() {
            guard scrollMonitor == nil else { return }
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                let consumed = MainActor.assumeIsolated { self?.handleScroll(event) ?? false }
                return consumed ? nil : event
            }
        }

        private func handleScroll(_ event: NSEvent) -> Bool {
            guard let window = attachedWindow,
                  let chrome,
                  chrome.model.isActive,
                  event.window === window,
                  event.momentumPhase.isEmpty,
                  !chrome.isHoveringChrome,
                  !chrome.isPopoverOpen,
                  !chrome.model.controlsHeld else { return false }

            let mods = event.modifierFlags.intersection([.command, .control, .shift, .option])
            if mods.contains(.command) || mods.contains(.control) { return false }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            let isSeek = abs(dx) > abs(dy) || mods.contains(.shift) || mods.contains(.option)

            if isSeek {
                let raw = abs(dx) > abs(dy) ? dx : dy
                guard raw != 0 else { return false }
                let direction = event.isDirectionInvertedFromDevice ? -raw : raw
                if event.hasPreciseScrollingDeltas {
                    seekAccumulator += Double(direction)
                    let threshold = 28.0
                    guard abs(seekAccumulator) >= threshold else { return true }
                    let steps = Int((seekAccumulator / threshold).rounded(.towardZero))
                    seekAccumulator -= Double(steps) * threshold
                    if steps != 0 {
                        chrome.seek(Double(steps) * 5)
                    }
                } else {
                    chrome.seek(direction > 0 ? 5 : -5)
                }
                return true
            }

            guard dy != 0 else { return false }
            let up = event.isDirectionInvertedFromDevice ? -dy : dy
            if event.hasPreciseScrollingDeltas {
                volumeAccumulator += Double(up) * 0.25
                if abs(volumeAccumulator) >= 1 {
                    let step = volumeAccumulator.rounded(.towardZero)
                    volumeAccumulator -= step
                    chrome.changeVolume(step)
                }
            } else {
                chrome.changeVolume(up > 0 ? 5 : -5)
            }
            return true
        }
    }
}

enum PlayerFormat {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func speed(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        if abs(rounded - rounded.rounded()) < 0.005 {
            return "\(Int(rounded.rounded()))×"
        }
        return String(format: "%g×", rounded)
    }
}
