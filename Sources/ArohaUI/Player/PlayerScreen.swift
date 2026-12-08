import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// CONTRACT: the full-window player (video + plugin overlays + controls + menus). RootView shows it over everything
/// while `PlayerModel.shared.isActive`.
///
/// Layers, bottom to top: video, plugin overlays `.belowControls`, buffering / error / ended states, plugin `.hud`
/// overlays, the debug HUD and OSD, the controls (fade after 2.5 s without mouse movement, the cursor hides with
/// them), skip / next pills, plugin `.top` overlays, the screenshot toast.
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

    @State private var chrome = PlayerChrome()

    public var body: some View {
        let model = PlayerModel.shared
        let host = PluginHost.shared
        ZStack {
            Color.black
            PlayerVideoView()
            overlays(host, .belowControls, model)
            PlayerStateLayer(model: model)
            overlays(host, .hud, model)
            if chrome.showStats { PlayerStatsHUD(model: model).transition(.opacity) }
            PlayerOSD(model: model)
            PlayerChromeLayer(model: model, chrome: chrome)
            overlays(host, .top, model)
            PlayerScreenshotToast(chrome: chrome)
        }
        .ignoresSafeArea()
        .contentShape(Rectangle())
        .onContinuousHover { phase in
            if case .active = phase { chrome.activity() }
        }
        .gesture(TapGesture(count: 2).onEnded { chrome.toggleFullscreen() })
        .simultaneousGesture(TapGesture(count: 1).onEnded {
            guard chrome.acceptsVideoClick, [.playing, .paused, .buffering].contains(model.phase) else { return }
            model.togglePause()
            chrome.activity()
        })
        .contextMenu { PlayerContextMenu(model: model, chrome: chrome) }
        .background(PlayerWindowReader { chrome.attach($0) })
        .onAppear { chrome.start() }
        .onDisappear { chrome.stop() }
        .onChange(of: model.phase) { chrome.activity() }
        .animation(.easeInOut(duration: 0.25), value: chrome.controlsVisible)
        .animation(.easeInOut(duration: 0.2), value: chrome.showStats)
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

/// The player window's UI state: controls visibility, cursor, full screen, keys, toasts.
@MainActor @Observable
final class PlayerChrome {
    var controlsVisible = true
    var isFullscreen = false
    var showStats = false
    var hoveringControls = false
    var popoverOpen = false
    var screenshot: URL?
    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var lastActivity = Date()
    @ObservationIgnored private var lastClickConsumed = Date.distantPast
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var enteredFullscreen = false

    static let hideDelay: TimeInterval = 2.5

    var model: PlayerModel { .shared }

    /// A click on a control also reaches the video's tap gesture: controls report their clicks so the video ignores them.
    var acceptsVideoClick: Bool { Date().timeIntervalSince(lastClickConsumed) > 0.3 && !hoveringControls }
    func consumeClick() { lastClickConsumed = Date() }

    func activity() {
        lastActivity = Date()
        if !controlsVisible { controlsVisible = true; setWindowButtons(visible: true) }
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.handleKey(event) ?? false } ? nil : event
        }
        activity()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        setWindowButtons(visible: true)
        NSCursor.setHiddenUntilMouseMoves(false)
        if enteredFullscreen, let window, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
    }

    func attach(_ window: NSWindow?) {
        guard let window, window !== self.window else { return }
        self.window = window
        isFullscreen = window.styleMask.contains(.fullScreen)
        let center = NotificationCenter.default
        observers.forEach(center.removeObserver)
        observers = [
            center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isFullscreen = true }
            },
            center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isFullscreen = false; self?.enteredFullscreen = false }
            },
        ]
    }

    private func tick() {
        let keep = model.isPaused || model.phase != .playing || hoveringControls || popoverOpen || model.controlsHeld
            || window?.isKeyWindow == false
        let visible = keep || Date().timeIntervalSince(lastActivity) < Self.hideDelay
        guard visible != controlsVisible else { return }
        controlsVisible = visible
        setWindowButtons(visible: visible)
        if !visible, let window, window.isKeyWindow,
           window.contentView.map({ $0.bounds.contains($0.convert(window.mouseLocationOutsideOfEventStream, from: nil)) }) == true {
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    /// The traffic lights fade with the controls (windowed mode).
    private func setWindowButtons(visible: Bool) {
        guard let window, !window.styleMask.contains(.fullScreen) else { return }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.animator().alphaValue = visible ? 1 : 0
        }
    }

    func toggleFullscreen() {
        guard let window else { return }
        if !window.styleMask.contains(.fullScreen) { enteredFullscreen = true }
        window.toggleFullScreen(nil)
    }

    func close() {
        model.stop()
    }

    func takeScreenshot() {
        Task {
            if let url = await model.screenshot() { screenshot = url }
        }
    }

    // MARK: Keys

    /// Returns true when the key was handled.
    private func handleKey(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, model.isActive else { return false }
        // Typing in a text field (a plugin popover, search) keeps its keys.
        if window.firstResponder is NSText { return false }
        let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let chars = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if mods == [.command, .shift], chars == "s" { takeScreenshot(); return true }
        if mods.contains(.command) || mods.contains(.control) || mods.contains(.option) { return false }
        let shift = mods.contains(.shift)
        activity()
        switch event.keyCode {
        case 49: model.togglePause(); return true
        case 123: seek(-(shift ? model.seekLongSeconds : model.seekShortSeconds)); return true
        case 124: seek(shift ? model.seekLongSeconds : model.seekShortSeconds); return true
        case 126: changeVolume(+5); return true
        case 125: changeVolume(-5); return true
        case 53:
            if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { close() }
            return true
        default: break
        }
        switch chars {
        case "f": toggleFullscreen()
        case "m":
            model.toggleMute()
            model.osdMessage = model.isMuted ? "取消静音" : "静音"
        case "[": stepSpeed(-1)
        case "]": stepSpeed(+1)
        case "s": model.cycleSubtitle()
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
        let v = min(max(model.volume + delta, 0), 100)
        model.setVolume(v)
        if model.isMuted { model.toggleMute() }
        model.osdMessage = "音量 \(Int(v))%"
    }

    static let speeds: [Double] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2, 3]

    func stepSpeed(_ direction: Int) {
        let current = Self.speeds.firstIndex { abs($0 - model.speed) < 0.01 } ?? 2
        let next = Self.speeds[min(max(current + direction, 0), Self.speeds.count - 1)]
        model.setSpeed(next)
        model.osdMessage = "速度 \(PlayerFormat.speed(next))"
    }
}

/// Reports the hosting window.
struct PlayerWindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void
    func makeNSView(context: Context) -> NSView { ReaderView(onWindow: onWindow) }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class ReaderView: NSView {
        let onWindow: (NSWindow?) -> Void
        init(onWindow: @escaping (NSWindow?) -> Void) { self.onWindow = onWindow; super.init(frame: .zero) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let window = window
            DispatchQueue.main.async { [onWindow] in onWindow(window) }
        }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

enum PlayerFormat {
    static func time(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let s = Int(seconds)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func speed(_ value: Double) -> String {
        value == value.rounded() ? "\(Int(value))×" : String(format: "%g×", value)
    }
}
