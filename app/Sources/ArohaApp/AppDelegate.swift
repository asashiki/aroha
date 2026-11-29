import AppKit
import SwiftUI
import ObjectiveC
import ArohaKit
import PlayerCore
import EmbyKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var player: ArohaPlayer!
    let library = LibraryModel()
    let hud = HUDPanel()
    var libraryWindow: NSWindow!
    var ipc: UnixSocket.Server?
    var keyMonitor: Any?

    // HUD policy: pinned by Tab, or shown automatically while paused.
    var hudPinned = false
    var paused = false

    // Emby session bookkeeping
    struct EmbySession { var item: EmbyItem; var client: EmbyClient; var store: LibraryStore; var playSession: String? }
    var emby: EmbySession?
    var lastReport = Date.distantPast
    var lastPosition: Double = 0

    func applicationDidFinishLaunching(_ n: Notification) {
        guard let p = ArohaPlayer() else {
            let a = NSAlert(); a.messageText = "无法初始化 libmpv"; a.runModal(); NSApp.terminate(nil); return
        }
        player = p
        player.onEvent = { [weak self] e in self?.handle(e) }
        player.onSnapshot = { [weak self] s in self?.snapshot(s) }
        hud.model.onRecipe = { [weak self] id in _ = self?.player.setRecipe(id) }
        hud.model.onRife = { [weak self] in self?.toggleRife() }
        library.onPlay = { [weak self] item in self?.playEmby(item) }

        buildMenu()
        buildLibraryWindow()
        installKeyMonitor()
        startIPC()
        NSApp.activate(ignoringOtherApps: true)

        // `Aroha.app --args <path>` / `open -a Aroha file.mkv`
        let args = ProcessInfo.processInfo.arguments.dropFirst().filter { !$0.hasPrefix("-") }
        if let f = args.first, FileManager.default.fileExists(atPath: f) { playFile(f) }
    }

    func application(_ app: NSApplication, open urls: [URL]) { if let u = urls.first { playFile(u.path) } }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool { libraryWindow.makeKeyAndOrderFront(nil); return true }

    func applicationWillTerminate(_ n: Notification) {
        reportEmby("stop")
        ipc?.stop()
        player?.shutdown()
    }

    // MARK: windows & menu

    func buildLibraryWindow() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 800),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.appearance = NSAppearance(named: .darkAqua)
        w.backgroundColor = NSColor(red: 0.055, green: 0.047, blue: 0.043, alpha: 1)
        w.isReleasedWhenClosed = false
        w.setFrameAutosaveName("AroHaLibrary")
        let root = LibraryRoot(openFile: { [weak self] in self?.openFilePanel() }).environmentObject(library)
        let host = NSHostingView(rootView: root)
        w.contentView = host
        w.registerForDraggedTypes([.fileURL])
        let drop = DropView(frame: .zero); drop.onDrop = { [weak self] p in self?.playFile(p) }
        drop.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(drop)
        NSLayoutConstraint.activate([drop.leadingAnchor.constraint(equalTo: host.leadingAnchor), drop.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                                     drop.topAnchor.constraint(equalTo: host.topAnchor), drop.bottomAnchor.constraint(equalTo: host.bottomAnchor)])
        if w.frame.origin == .zero { w.center() }
        w.makeKeyAndOrderFront(nil)
        libraryWindow = w
    }

    func buildMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let am = NSMenu()
        am.addItem(withTitle: "关于 Aroha", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        am.addItem(.separator())
        am.addItem(withTitle: "隐藏 Aroha", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        am.addItem(withTitle: "退出 Aroha", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = am
        let fileItem = NSMenuItem(); main.addItem(fileItem)
        let fm = NSMenu(title: "文件")
        fm.addItem(withTitle: "打开…", action: #selector(openFileMenu), keyEquivalent: "o")
        fm.addItem(withTitle: "媒体库", action: #selector(showLibrary), keyEquivalent: "l")
        fm.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fm
        let editItem = NSMenuItem(); main.addItem(editItem)
        let em = NSMenu(title: "编辑")
        em.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        em.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        em.addItem(withTitle: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = em
        NSApp.mainMenu = main
    }

    @objc func openFileMenu() { openFilePanel() }
    @objc func showLibrary() { libraryWindow.makeKeyAndOrderFront(nil) }

    func openFilePanel() {
        let p = NSOpenPanel(); p.allowsMultipleSelection = false; p.canChooseDirectories = false
        if p.runModal() == .OK, let u = p.url { playFile(u.path) }
    }

    // MARK: playback entry points

    func playFile(_ path: String) {
        reportEmby("stop"); emby = nil
        player.play(PlayRequest(url: path, title: (path as NSString).lastPathComponent, source: "file"))
    }

    func playEmby(_ item: EmbyItem) {
        guard let c = library.client, let st = library.store else { return }
        reportEmby("stop")
        Task {
            do {
                let pb = try await c.playback(itemId: item.Id)
                emby = EmbySession(item: item, client: c, store: st, playSession: pb.playSessionId)
                lastPosition = item.resumeSeconds
                player.play(PlayRequest(url: pb.url, title: titleFor(item), source: "emby:\(item.Id)",
                                        userAgent: pb.userAgent, start: item.resumeSeconds > 30 ? item.resumeSeconds : nil))
                reportEmby("start")
            } catch {
                let a = NSAlert(); a.messageText = "无法播放"; a.informativeText = error.localizedDescription; a.runModal()
            }
        }
    }

    func playEmbyId(_ id: String) -> String? {
        guard let c = library.client else { return "还没有登录 Emby 服务器" }
        Task {
            if let it = try? await c.item(id) { playEmby(it) }
            else { NSLog("[aroha] emby item %@ not found", id) }
        }
        return nil
    }

    func titleFor(_ i: EmbyItem) -> String {
        i.isEpisode ? "\(i.SeriesName ?? "") · 第 \(i.IndexNumber ?? 0) 话 \(i.Name ?? "")" : (i.Name ?? "")
    }

    func reportEmby(_ kind: String) {
        guard let s = emby else { return }
        let ticks = Int64(lastPosition * 10_000_000)
        let ps = paused
        Task.detached {
            if !(await s.client.report(kind, itemId: s.item.Id, ticks: ticks, playSession: s.playSession, paused: ps)), kind != "progress" {
                s.store.enqueue(itemId: s.item.Id, kind: kind, ticks: ticks, session: s.playSession)
            }
        }
        if kind == "stop" { lastReport = .distantPast }
    }

    // MARK: player events

    func handle(_ e: PlayerEvent) {
        switch e {
        case .videoWindow(let on):
            if on { attachHUDSoon() } else { hud.detach() }
        case .fileLoaded:
            attachHUDSoon()
        case .pause(let p):
            paused = p
            player.setHUDVisible(updateHUD())
            if emby != nil { reportEmby("progress") }
        case .ended(let src, let pos, let reachedEnd):
            if src.hasPrefix("emby:") {
                if pos > 0 { lastPosition = pos }
                if reachedEnd, let d = emby?.item.RunTimeTicks { lastPosition = Double(d) / 10_000_000 }
                reportEmby("stop"); emby = nil
                library.refresh()
            }
            hud.setShown(false)
        case .fullscreen:
            hud.layoutInHost()
        }
    }

    func snapshot(_ s: PerfSnapshot) {
        if hud.shown { hud.model.snap = s }
        if s.playing { lastPosition = s.media.position }
        if emby != nil, s.playing, !s.media.paused, Date().timeIntervalSince(lastReport) > 10 {
            lastReport = Date(); reportEmby("progress")
        }
    }

    /// Locate mpv's own NSWindow (its class comes from libmpv) — same approach as Tigerest's MpvVideoItemMac.mm.
    var mpvWindow: NSWindow? {
        NSApp.windows.first { w in
            guard w !== hud, w !== libraryWindow, let img = class_getImageName(type(of: w)) else { return false }
            return String(cString: img).contains("libmpv")
        }
    }

    func attachHUDSoon() {
        for delay in [0.05, 0.4, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let w = self.mpvWindow else { return }
                w.collectionBehavior.insert(.fullScreenPrimary)
                self.hud.attach(to: w)
            }
        }
    }

    @discardableResult func updateHUD() -> Bool {
        let want = hudPinned || paused
        hud.setShown(want)
        return want
    }

    func toggleHUD(_ on: Bool? = nil) {
        hudPinned = on ?? !hudPinned
        player.setHUDVisible(updateHUD())
        if hud.shown { DispatchQueue.global().async { [player] in let s = player!.snapshot(); DispatchQueue.main.async { self.hud.model.snap = s } } }
    }

    func toggleRife() {
        let on = !hud.model.snap.pipeline.rife.requested
        player.setRife(on)
    }

    // MARK: keys — mpv's Cocoa window has no keyDown handler when embedded; route them ourselves.

    func installKeyMonitor() {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] ev in
            guard let self, let w = ev.window, w === self.mpvWindow || w === self.hud else { return ev }
            if ev.type == .leftMouseDown {
                if ev.clickCount == 2 { self.player.toggleFullscreen(); return nil }
                return ev
            }
            if ev.modifierFlags.contains(.command) { return ev }
            switch ev.keyCode {
            case 49: self.player.togglePause()                    // space
            case 48: self.toggleHUD()                             // tab
            case 123: self.player.seek(-5)                        // ←
            case 124: self.player.seek(5)                         // →
            case 126: self.player.volume(5)                       // ↑
            case 125: self.player.volume(-5)                      // ↓
            case 53:                                              // esc
                if self.hud.model.snap.media.fullscreen || (w.styleMask.contains(.fullScreen)) { self.player.setFullscreen(false) } else { self.player.stop() }
            default:
                switch ev.charactersIgnoringModifiers?.lowercased() {
                case "f": self.player.toggleFullscreen()
                case "i": self.toggleHUD()
                case "r": self.toggleRife()
                case "q": self.player.stop()
                case let c? where ["1", "2", "3", "4"].contains(c):
                    _ = self.player.setRecipe(Recipes.all[Int(c)! - 1].id)
                default: return ev
                }
            }
            return nil
        }
    }

    // MARK: IPC (CLI / agents)

    func startIPC() {
        let server = UnixSocket.Server { [weak self] req in
            guard let self else { return IPCResponse(ok: false, error: "shutting down") }
            if req.cmd == "snapshot" { return IPCResponse(ok: true, snapshot: self.player.snapshot()) }
            return DispatchQueue.main.sync { self.command(req) }
        }
        do { try server.start(); ipc = server } catch { NSLog("[aroha] IPC: %@", error.localizedDescription) }
    }

    func command(_ r: IPCRequest) -> IPCResponse {
        let a = r.args
        func onOff(_ cur: Bool) -> Bool { a.first == "on" ? true : (a.first == "off" ? false : !cur) }
        switch r.cmd {
        case "play":
            guard var t = a.first else { return IPCResponse(ok: false, error: "缺少目标") }
            for o in a.dropFirst() {
                if o == "rife" { player.setRife(true) }
                if o.hasPrefix("recipe="), !player.setRecipe(String(o.dropFirst(7))) { return IPCResponse(ok: false, error: "没有这个配方") }
            }
            if a.contains("fs") { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.player.setFullscreen(true) } }
            if t.hasPrefix("emby:") {
                t.removeFirst(5)
                if let err = playEmbyId(t) { return IPCResponse(ok: false, error: err) }
                return IPCResponse(ok: true, message: "正在通过 Emby PlaybackInfo 打开 \(t)")
            }
            playFile(t)
            return IPCResponse(ok: true, message: "正在播放 \((t as NSString).lastPathComponent)")
        case "recipe":
            guard let n = a.first, player.setRecipe(n) else { return IPCResponse(ok: false, error: "没有这个配方：\(a.first ?? "")；可选 \(Recipes.all.map(\.id).joined(separator: " / "))") }
            return IPCResponse(ok: true, message: "配方 → \(n)")
        case "rife":
            let on = onOff(hud.model.snap.pipeline.rife.requested)
            player.setRife(on)
            return IPCResponse(ok: true, message: "RIFE 请求 → \(on ? "开" : "关")（是否真正生效看 aroha doctor）")
        case "pause":
            switch a.first { case "pause": player.setPause(true); case "resume": player.setPause(false); default: player.togglePause() }
            return IPCResponse(ok: true)
        case "stop": player.stop(); return IPCResponse(ok: true)
        case "fullscreen":
            if a.first == "on" { player.setFullscreen(true) } else if a.first == "off" { player.setFullscreen(false) } else { player.toggleFullscreen() }
            return IPCResponse(ok: true)
        case "hud":
            toggleHUD(a.first == "on" ? true : (a.first == "off" ? false : nil))
            return IPCResponse(ok: true, message: "HUD → \(hudPinned ? "显示" : "隐藏")")
        case "seek":
            player.seek(Double(a.first ?? "0") ?? 0); return IPCResponse(ok: true)
        default:
            return IPCResponse(ok: false, error: "未知命令 \(r.cmd)")
        }
    }
}

/// Transparent overlay that accepts dropped video files without intercepting clicks.
final class DropView: NSView {
    var onDrop: ((String) -> Void)?
    override init(frame: NSRect) { super.init(frame: frame); registerForDraggedTypes([.fileURL]) }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }
    override func draggingEntered(_ s: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ s: NSDraggingInfo) -> Bool {
        guard let u = (s.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL])?.first else { return false }
        onDrop?(u.path); return true
    }
}
