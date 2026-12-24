import SwiftUI
import AppKit
import AVKit
import Network
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// 投屏: AirPlay audio output, and Aroha → Aroha on the LAN (the receiver plays the same server item itself; the
/// sender becomes a remote control).
@MainActor
final class CastPlugin: BuiltinPlugin {
    static let manifest = PluginManifest(
        id: "aroha.cast", name: "投屏",
        summary: "局域网 Aroha 互投遥控与 AirPlay 音频输出",
        symbol: "tv.and.mediabox", tint: "#5E8BFF", enabledByDefault: true,
        config: [
            ConfigField(key: "receive", title: "允许本机接收投屏", type: .toggle, defaultValue: "false",
                        help: "开启后本机在局域网内可见，其他 Mac 投屏时显示 4 位配对码"),
        ],
        category: "投屏"
    )

    required init() {}

    private var controller: CastController?

    func activate(_ context: PluginContext) async {
        let controller = CastController(settings: context.settings)
        self.controller = controller
        controller.start()

        context.add(PlayerControl(id: "cast.airplay", order: 90, fallbackMenu: PluginMenuItem(
            id: "cast.airplay.menu", title: "AirPlay 声音输出…", symbol: "airplayaudio", kind: .action { CastController.openSoundSettings() }
        )) { _ in
            AirPlayRouteButton()
                .frame(width: 28, height: 28)
                .help("AirPlay 音频输出")
        })

        context.add(PlayerMenuEntry(id: "cast.player", placement: .both, order: 60) { player in
            // The other Mac opens the item on its own; a download is only on this one.
            guard let item = player.request?.item, !item.isLocalShow else { return nil }
            return controller.castMenu(title: "投屏到…") { receiver in
                controller.cast(item: item, position: player.position, to: receiver, stopLocal: true)
            }
        })
        context.add(ItemAction(id: "cast.item") { item in
            guard item.kind.isPlayable, !item.isLocalShow else { return nil }
            return controller.castMenu(title: "投屏到…") { receiver in
                let position = WorkStore.shared.state(of: item, server: item.user).position
                controller.cast(item: item, position: position, to: receiver, stopLocal: false)
            }
        })
    }

    func deactivate() {
        controller?.shutdown()
        controller = nil
    }
}

// MARK: - Controller

@MainActor @Observable
final class CastController {
    let settings: PluginSettings
    let deviceName = Host.current().localizedName ?? "Mac"

    private(set) var receivers: [CastBrowser.Receiver] = []
    private(set) var receiving = false
    private(set) var receiverState = ""
    /// Sender side: the receiver we control and its last status.
    private(set) var remoteName: String?
    private(set) var remoteStatus: CastMessage?
    private(set) var remoteError: String?

    @ObservationIgnored private let browser = CastBrowser()
    @ObservationIgnored private var server: CastReceiverServer?
    @ObservationIgnored private var sender: CastSenderClient?
    @ObservationIgnored private var codePanel: CastPanel?
    @ObservationIgnored private var pairingPanel: CastPanel?
    @ObservationIgnored private var remotePanel: CastPanel?
    @ObservationIgnored private var broadcastTask: Task<Void, Never>?
    @ObservationIgnored private var defaultsObserver: NSObjectProtocol?

    init(settings: PluginSettings) { self.settings = settings }

    func start() {
        browser.onChange = { [weak self] list in
            Task { @MainActor in self?.receivers = list }
        }
        browser.start(excluding: deviceName)
        syncReceiver()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.syncReceiver() }
        }
    }

    func shutdown() {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        setBroadcasting(false)
        browser.stop()
        server?.stop()
        server = nil
        sender?.close()
        sender = nil
        codePanel?.close()
        codePanel = nil
        pairingPanel?.close()
        pairingPanel = nil
        remotePanel?.close()
        remotePanel = nil
    }

    static func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") { NSWorkspace.shared.open(url) }
    }

    // MARK: Receiver

    func syncReceiver() {
        let wanted = settings.bool("receive")
        guard wanted != receiving else { return }
        receiving = wanted
        if wanted {
            let server = CastReceiverServer(name: deviceName)
            server.onPairingCode = { [weak self] sender, code in
                Task { @MainActor in self?.showCode(code, from: sender) }
            }
            server.onPaired = { [weak self] sender in
                Task { @MainActor in
                    self?.codePanel?.close()
                    self?.codePanel = nil
                    PluginHost.shared.toast = "\(sender) 已连接投屏"
                }
            }
            server.onSendersChanged = { [weak self] hasSenders in
                Task { @MainActor in self?.setBroadcasting(hasSenders) }
            }
            server.onMessage = { [weak self] message, reply in
                let reply = reply
                Task { @MainActor in self?.handleRemote(message, reply: reply) }
            }
            server.onState = { [weak self] state in
                Task { @MainActor in self?.receiverState = state }
            }
            do { try server.start() } catch { receiverState = "接收投屏失败：\(error.localizedDescription)" }
            self.server = server
        } else {
            setBroadcasting(false)
            server?.stop()
            server = nil
            codePanel?.close()
            codePanel = nil
            receiverState = ""
        }
    }

    private func setBroadcasting(_ active: Bool) {
        broadcastTask?.cancel()
        broadcastTask = nil
        guard active else { return }
        broadcastTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.server != nil else { break }
                self.broadcastStatus()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func showCode(_ code: String, from sender: String) {
        codePanel?.close()
        codePanel = CastPanel(title: "投屏配对", size: CGSize(width: 300, height: 170)) {
            VStack(spacing: 10) {
                Text("「\(sender)」想投屏到本机").font(.system(size: 13))
                Text(code).font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit()).kerning(8)
                Text("在对方 Mac 上输入这个配对码").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .padding(20)
        }
    }

    private func handleRemote(_ message: CastMessage, reply: @escaping @Sendable (CastMessage) -> Void) {
        let player = PlayerModel.shared
        switch message.t {
        case "play":
            guard let serverId = message.serverId, let itemId = message.itemId else { return }
            guard let client = ServerManager.shared.client(serverId) else {
                return reply(.error("接收端没有登录这台媒体服务器，请先在接收端登录同一台服务器"))
            }
            Task {
                do {
                    let item = try await client.item(itemId)
                    try await PlaybackLauncher.shared.play(item, at: message.position ?? 0)
                    NSApp.activate()
                } catch {
                    reply(.error("接收端播放失败：\(error.localizedDescription)"))
                }
            }
        case "cmd":
            switch message.c {
            case "play": player.play()
            case "pause": player.pause()
            case "toggle": player.togglePause()
            case "seek": if let v = message.v { player.seek(to: v) }
            case "seekBy": if let v = message.v { player.seek(by: v) }
            case "volume": if let v = message.v { player.setVolume(v) }
            case "stop": player.stop()
            default: break
            }
            broadcastStatus()
        default:
            break
        }
    }

    func broadcastStatus() {
        guard let server else { return }
        let player = PlayerModel.shared
        var status = CastMessage(t: "status")
        status.title = player.request?.title
        status.subtitle = player.request?.subtitle
        status.position = player.position
        status.duration = player.duration
        status.paused = player.isPaused
        status.v = player.volume
        status.phase = switch player.phase {
        case .idle: "idle"
        case .loading, .buffering: "loading"
        case .playing: "playing"
        case .paused: "paused"
        case .ended: "ended"
        case .failed(let m): "failed: \(m)"
        }
        server.broadcast(status)
    }

    // MARK: Sender

    func castMenu(title: String, cast: @escaping @MainActor (CastBrowser.Receiver) -> Void) -> PluginMenuItem {
        var children = receivers.map { receiver in
            PluginMenuItem(id: "cast.to.\(receiver.name)", title: receiver.name, symbol: "desktopcomputer", kind: .action { cast(receiver) })
        }
        if children.isEmpty {
            children = [PluginMenuItem(id: "cast.none", title: "没有发现接收端", disabled: true, kind: .action {})]
        }
        return PluginMenuItem(id: "cast.menu", title: title, symbol: "tv.and.mediabox", kind: .submenu(children))
    }

    func cast(item: MediaItem, position: Double, to receiver: CastBrowser.Receiver, stopLocal: Bool) {
        sender?.close()
        pairingPanel?.close()
        pairingPanel = nil
        remoteStatus = nil
        remoteError = nil
        remoteName = receiver.name
        let client = CastSenderClient(endpoint: receiver.endpoint, name: deviceName)
        client.codeProvider = { [weak self] name, wrong, completion in
            Task { @MainActor in
                guard let self else { completion(nil); return }
                self.askCode(receiver: name, wrong: wrong, completion: completion)
            }
        }
        client.onPaired = { [weak self] in
            Task { @MainActor in
                self?.pairingPanel?.close()
                self?.pairingPanel = nil
                if stopLocal { PlayerModel.shared.stop() }
                self?.showRemote()
            }
        }
        client.onStatus = { [weak self] status in Task { @MainActor in self?.remoteStatus = status } }
        client.onError = { [weak self] message in Task { @MainActor in self?.remoteError = message; PluginHost.shared.toast = message } }
        client.onClose = { [weak self] reason in
            Task { @MainActor in
                if let reason { PluginHost.shared.toast = reason }
                self?.remoteName = nil
                self?.sender = nil
                self?.pairingPanel?.close()
                self?.pairingPanel = nil
                self?.remotePanel?.close()
                self?.remotePanel = nil
            }
        }
        var play = CastMessage(t: "play")
        play.serverId = item.ref.serverId
        play.itemId = item.ref.itemId
        play.position = position
        client.send(play)
        client.connect()
        sender = client
    }

    func remote(_ message: CastMessage) { sender?.send(message) }

    func disconnect() {
        sender?.close()
        sender = nil
        remoteName = nil
        pairingPanel?.close()
        pairingPanel = nil
        remotePanel?.close()
        remotePanel = nil
    }

    private func showRemote() {
        remotePanel?.close()
        remotePanel = CastPanel(title: "投屏遥控", size: CGSize(width: 360, height: 170)) { CastRemoteView(controller: self) }
    }

    /// Non-blocking SwiftUI pairing window so the main run loop & player never freeze.
    private func askCode(receiver: String, wrong: Bool, completion: @escaping @Sendable (String?) -> Void) {
        pairingPanel?.close()
        var answered = false
        let finish: @MainActor (String?) -> Void = { [weak self] value in
            guard !answered else { return }
            answered = true
            self?.pairingPanel?.close()
            self?.pairingPanel = nil
            completion(value)
        }
        pairingPanel = CastPanel(
            title: "投屏配对",
            size: CGSize(width: 340, height: 176),
            activates: true,
            onClose: { finish(nil) }
        ) {
            CastPairingView(
                receiver: receiver,
                wrong: wrong,
                onSubmit: { code in finish(code) },
                onCancel: { finish(nil) }
            )
        }
    }
}

// MARK: - Views

private struct CastPairingView: View {
    let receiver: String
    let wrong: Bool
    let onSubmit: @MainActor (String) -> Void
    let onCancel: @MainActor () -> Void

    @State private var code = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(wrong ? "配对码不对，请重新输入" : "输入「\(receiver)」上显示的配对码")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(wrong ? Theme.error : Theme.onBackground)
            Text("4 位数字，显示在接收端屏幕上。")
                .font(.system(size: 12))
                .foregroundStyle(Theme.tertiaryText)
            TextField("0000", text: $code)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 16, weight: .medium).monospacedDigit())
                .focused($focused)
                .onSubmit {
                    let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { onSubmit(trimmed) }
                }
            HStack {
                Spacer()
                Button("取消", action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("配对") {
                    onSubmit(code.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Theme.accent)
                .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(18)
        .background(Theme.background)
        .onAppear { focused = true }
    }
}

/// The remote control: the receiver's title, position, play/pause, ±10 s, a scrubber, stop.
struct CastRemoteView: View {
    let controller: CastController
    @State private var drag: Double?

    var body: some View {
        let status = controller.remoteStatus
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "tv.and.mediabox")
                Text("正在投屏到 \(controller.remoteName ?? "")").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("断开") { controller.disconnect() }.controlSize(.small)
            }
            Text(status?.title ?? "等待接收端开始播放…").font(.system(size: 13)).lineLimit(1)
            if let error = controller.remoteError {
                Text(error).font(.system(size: 11)).foregroundStyle(.orange).lineLimit(2)
            }
            let duration = max(status?.duration ?? 0, 1)
            Slider(value: Binding(get: { drag ?? status?.position ?? 0 }, set: { drag = $0 }), in: 0...duration) { editing in
                if !editing, let drag { controller.remote(.command("seek", drag)); self.drag = nil }
            }
            .controlSize(.small)
            HStack(spacing: 18) {
                Text(Self.time(status?.position ?? 0) + " / " + Self.time(status?.duration ?? 0))
                    .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                Spacer()
                Button { controller.remote(.command("seekBy", -10)) } label: { Image(systemName: "gobackward.10") }
                Button { controller.remote(.command("toggle")) } label: {
                    Image(systemName: status?.paused ?? true ? "play.fill" : "pause.fill")
                }
                Button { controller.remote(.command("seekBy", 10)) } label: { Image(systemName: "goforward.10") }
                Button { controller.remote(.command("stop")) } label: { Image(systemName: "stop.fill") }
            }
            .buttonStyle(.plain)
            .font(.system(size: 16))
        }
        .padding(16)
    }

    static func time(_ s: Double) -> String {
        let s = Int(max(s, 0))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// System AirPlay route picker (audio output).
struct AirPlayRouteButton: NSViewRepresentable {
    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.isRoutePickerButtonBordered = false
        view.setRoutePickerButtonColor(.white, for: .normal)
        return view
    }
    func updateNSView(_ nsView: AVRoutePickerView, context: Context) {}
}

/// A small floating utility window hosting SwiftUI.
@MainActor
final class CastPanel: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    private var onClose: (@MainActor () -> Void)?

    init<V: View>(
        title: String,
        size: CGSize,
        activates: Bool = false,
        onClose: (@MainActor () -> Void)? = nil,
        @ViewBuilder content: () -> V
    ) {
        self.onClose = onClose
        var style: NSWindow.StyleMask = [.titled, .closable, .utilityWindow]
        if !activates { style.insert(.nonactivatingPanel) }
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        super.init()
        panel.title = title
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.delegate = self
        panel.contentView = NSHostingView(rootView: content())
        if activates {
            panel.center()
            panel.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } else {
            if let screen = NSScreen.main?.visibleFrame {
                panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - size.width - 24, y: screen.maxY - 24))
            }
            panel.orderFrontRegardless()
        }
    }

    func close() {
        onClose = nil
        panel.delegate = nil
        panel.close()
    }

    func windowWillClose(_ notification: Notification) {
        let cb = onClose
        onClose = nil
        cb?()
    }
}
