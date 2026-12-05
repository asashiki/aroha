import AppKit
import SwiftUI
import ObjectiveC
import ArohaKit
import PlayerCore
import EmbyKit
import Telemetry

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
        hud.model.onRecipe = { [weak self] id in _ = self?.userSetRecipe(id) }
        hud.model.onRife = { [weak self] in self?.toggleRife() }
        library.onPlay = { [weak self] item in self?.playEmby(item) }

        buildMenu()
        buildLibraryWindow()
        installSleepGuards()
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

    // MARK: display sleep / lock guard
    //
    // When the display sleeps or the session locks, macOS stops the display link: mpv's VO blocks in
    // MacCommon.swapBuffer, the core blocks in vo_wait_frame, every client call queues up — but audio keeps
    // playing. So: pause *before* that happens, and refuse to start playback while nothing can be presented.

    func installSleepGuards() {
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.player.setPause(true) }
        }
        let dn = DistributedNotificationCenter.default()
        for n in ["com.apple.screenIsLocked", "com.apple.screensaver.didstart"] {
            dn.addObserver(forName: Notification.Name(n), object: nil, queue: .main) { [weak self] _ in self?.player.setPause(true) }
        }
    }

    /// nil when the screen can present video, otherwise the reason it cannot.
    var presentationBlocker: String? {
        if DisplayState.locked { return "屏幕已锁定：macOS 不会呈现视频画面（音频却会继续），解锁后再播放" }
        if DisplayState.asleep { return "显示器已休眠：macOS 不会呈现视频画面，唤醒屏幕后再播放" }
        return nil
    }

    func refuseIfDark() -> Bool {
        guard let why = presentationBlocker else { return false }
        Log.fmt("[aroha] refuse playback: %@", why)
        return true
    }

    // MARK: playback entry points

    func playFile(_ path: String) {
        if refuseIfDark() { return }
        reportEmby("stop"); emby = nil
        applyShowMemory(RecipeMemory.key(file: path))
        player.play(PlayRequest(url: path, title: (path as NSString).lastPathComponent, source: "file"))
    }

    func playEmby(_ item: EmbyItem) {
        if refuseIfDark() { return }
        guard let c = library.client, let st = library.store else { return }
        reportEmby("stop")
        // switch the show now: a key pressed while PlaybackInfo loads belongs to this show, not the last one
        let key = RecipeMemory.key(server: c.server.id, seriesId: item.SeriesId, itemId: item.Id)
        showKey = key
        Task {
            do {
                let pb = try await c.playback(itemId: item.Id)
                emby = EmbySession(item: item, client: c, store: st, playSession: pb.playSessionId)
                lastPosition = item.resumeSeconds
                applyShowMemory(key)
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
            else { Log.fmt("[aroha] emby item %@ not found", id) }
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
            if on { attachHUDSoon() } else { hud.detach(); broughtFront = false }
        case .fileLoaded:
            setPlaying(!paused)
            attachHUDSoon()
        case .pause(let p):
            paused = p
            setPlaying(!p)
            player.setHUDVisible(updateHUD())
            if emby != nil { reportEmby("progress") }
        case .ended(let src, let pos, let reachedEnd):
            if src.hasPrefix("emby:") {
                if pos > 1 { lastPosition = pos }
                if reachedEnd, let d = emby?.item.RunTimeTicks { lastPosition = Double(d) / 10_000_000 }
                reportEmby("stop"); emby = nil
                library.refresh()
            }
            hud.setShown(false)
            setPlaying(false)
        case .fullscreen:
            hud.layoutInHost()
        }
    }

    func snapshot(_ s: PerfSnapshot) {
        if hud.shown { hud.model.snap = s; DispatchQueue.main.async { [hud] in if abs((hud.contentView?.fittingSize.height ?? 0) - hud.frame.height) > 1 { hud.layoutInHost() } } }
        // Only trust a real playback position (time-pos can read 0 before the resume seek lands).
        if s.playing, s.media.position > 1, !s.stalled { lastPosition = s.media.position }
        if emby != nil, s.playing, !s.media.paused, !s.stalled, s.media.position > 1, Date().timeIntervalSince(lastReport) > 10 {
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

    /// While frames flow: opt out of App Nap / background QoS throttling (RIFE runs on CPU threads inside
    /// libmpv's filter chain and starved at ~48 ms/frame without this). Released on pause / stop.
    var playActivity: NSObjectProtocol?
    func setPlaying(_ on: Bool) {
        if on, playActivity == nil {
            playActivity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled],
                                                                 reason: "Aroha video playback")
        } else if !on, let a = playActivity { ProcessInfo.processInfo.endActivity(a); playActivity = nil }
    }

    var broughtFront = false
    func attachHUDSoon() {
        for delay in [0.05, 0.4, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, let w = self.mpvWindow else { return }
                w.collectionBehavior.insert(.fullScreenPrimary)
                // Playback was requested (UI or CLI): bring the video to the front. With native-fs=no a
                // fullscreen window behind another app is occluded, and macOS stops presenting it.
                if !self.broughtFront {
                    self.broughtFront = true
                    NSApp.activate(ignoringOtherApps: true)
                    w.makeKeyAndOrderFront(nil)
                }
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

    func toggleRife() { userSetRife(!hud.model.snap.pipeline.rife.requested) }

    // MARK: per-show memory — hand-made choices stick to the show (series / folder)

    var showKey: String?
    var skipMemoryOnce = false

    @discardableResult func userSetRecipe(_ id: String) -> Bool {
        guard player.setRecipe(id) else { return false }
        if let k = showKey { RecipeMemory.shared.remember(k, recipe: id) }
        return true
    }

    func userSetRife(_ on: Bool) {
        player.setRife(on)
        if let k = showKey { RecipeMemory.shared.remember(k, interp: on) }
    }

    /// Called right before a new show starts: restore what the user chose for it last time, else auto.
    func applyShowMemory(_ k: String) {
        showKey = k
        if skipMemoryOnce { skipMemoryOnce = false; return }   // explicit CLI options win for this play
        let c = RecipeMemory.shared.get(k)
        _ = player.setRecipe(c?.recipe ?? "auto")
        if let i = c?.interp { player.setRife(i) }
        Log.info("[aroha] show memory \(k): recipe=\(c?.recipe ?? "auto") interp=\(c?.interp.map { $0 ? "on" : "off" } ?? "unchanged")")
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
                case "d":
                    self.hud.model.detailed.toggle(); self.toggleHUD(true)
                    DispatchQueue.main.async { self.hud.layoutInHost() }
                case "r": self.toggleRife()
                case "c": self.player.toggleCompare(); self.toggleHUD(true)
                case "q": self.player.stop()
                case "0", "a":
                    self.userSetRecipe("auto")
                case let c? where ["1", "2", "3", "4", "5", "6"].contains(c):
                    self.userSetRecipe(Recipes.all[Int(c)! - 1].id)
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
        do { try server.start(); ipc = server } catch { Log.fmt("[aroha] IPC: %@", error.localizedDescription) }
    }

    func command(_ r: IPCRequest) -> IPCResponse {
        let a = r.args
        func onOff(_ cur: Bool) -> Bool { a.first == "on" ? true : (a.first == "off" ? false : !cur) }
        switch r.cmd {
        case "play":
            guard var t = a.first else { return IPCResponse(ok: false, error: "缺少目标") }
            if let why = presentationBlocker { return IPCResponse(ok: false, error: why) }
            for o in a.dropFirst() {
                if o == "rife" { player.setRife(true); skipMemoryOnce = true }
                if o.hasPrefix("recipe=") {
                    if !player.setRecipe(String(o.dropFirst(7))) { return IPCResponse(ok: false, error: "没有这个配方") }
                    skipMemoryOnce = true
                }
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
            guard let n = a.first, userSetRecipe(n) else { return IPCResponse(ok: false, error: "没有这个配方：\(a.first ?? "")；可选 \(Recipes.all.map(\.id).joined(separator: " / "))") }
            return IPCResponse(ok: true, message: "配方 → \(n)" + (showKey.map { "（本番已记住：\($0)）" } ?? ""))
        case "rife":
            let on = onOff(hud.model.snap.pipeline.rife.requested)
            userSetRife(on)
            return IPCResponse(ok: true, message: "补帧请求 → \(on ? "开" : "关")（是否真正生效看 aroha doctor）")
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
        case "emby-import":
            guard let f = a.first else { return IPCResponse(ok: false, error: "缺少文件路径") }
            Task { if let e = await library.importServer(file: f) { library.lastError = "导入失败：\(e)" } }
            return IPCResponse(ok: true, message: "正在校验并导入（结果用 aroha library 查看）")
        case "library":
            let h = library.home
            let df = ISO8601DateFormatter()
            var lines = ["服务器：\(library.server.map { "\($0.name)（\($0.userName)）" } ?? "未登录")",
                         "状态：\(library.offline ? "离线，显示本地快照" : (library.refreshing ? "同步中" : "在线"))\(library.lastError.map { " · \($0)" } ?? "")",
                         "快照时间：\(h.updated.map { df.string(from: $0) } ?? "无")",
                         "继续观看 \(h.resume.count) 项：" + h.resume.prefix(5).map { "\($0.displayTitle)[\($0.Id)] \(Int($0.progress * 100))%" }.joined(separator: "；"),
                         "最近添加 \(h.latest.count) 项：" + h.latest.prefix(5).map { "\($0.Name ?? "")[\($0.Id)]" }.joined(separator: "；")]
            if let hs = library.searchHits { lines.append("搜索「\(library.searchText)」\(hs.count) 条：" + hs.prefix(6).map { "\($0.item.Name ?? "")@\($0.server.name)" }.joined(separator: "；")) }
            lines.append("媒体库 \(h.views?.count ?? 0) 个：" + (h.views ?? []).map { $0.Name ?? "" }.joined(separator: "；"))
            if let p = library.library { lines.append("媒体库页：\(p.view.Name ?? "") · 已载 \(p.items.count)/\(p.total.map(String.init) ?? "?") 部：" + p.items.prefix(5).map { $0.Name ?? "" }.joined(separator: "；")) }
            if let d = library.detail {
                let eps = d.seasons.flatMap { d.episodes[$0.Id] ?? [] } + (d.episodes["_"] ?? [])
                lines.append("详情页：\(d.series.Name ?? "") · \(d.seasons.count) 季 · \(eps.count) 集：" + eps.prefix(3).map { "\($0.Name ?? "")[\($0.Id)]" }.joined(separator: "；"))
            }
            return IPCResponse(ok: true, message: lines.joined(separator: "\n"))
        case "open-series":
            guard let id = a.first else { return IPCResponse(ok: false, error: "缺少 id") }
            library.openSeries(id); return IPCResponse(ok: true, message: "打开详情 \(id)")
        case "search":
            library.searchText = a.joined(separator: " "); library.search(library.searchText)
            return IPCResponse(ok: true, message: "搜索 \(library.searchText)")
        case "screenshot":
            guard let f = a.first else { return IPCResponse(ok: false, error: "缺少输出路径") }
            player.screenshot(f); return IPCResponse(ok: true, message: "截图 → \(f)")
        case "compare":
            if a.first == "on" { player.setCompare(true) } else if a.first == "off" { player.setCompare(false) } else { player.toggleCompare() }
            return IPCResponse(ok: true)
        case "back":
            library.goBack()
            return IPCResponse(ok: true, message: library.library.map { "回到媒体库 \($0.view.Name ?? "")" } ?? "回到首页")
        case "scroll-library":
            library.loadMore(); return IPCResponse(ok: true, message: "加载下一页")
        case "open-library":
            guard let k = a.first, let v = library.home.views?.first(where: { $0.Id == k || $0.Name == k })
            else { return IPCResponse(ok: false, error: "没有这个媒体库") }
            library.openLibrary(v); return IPCResponse(ok: true, message: "打开媒体库 \(v.Name ?? "")")
        case "refresh":
            library.refresh(); return IPCResponse(ok: true, message: "后台刷新中")
        case "set":
            guard a.count == 2 else { return IPCResponse(ok: false, error: "用法：set <mpv 属性> <值>") }
            player.setProperty(a[0], a[1]); return IPCResponse(ok: true, message: "\(a[0]) → \(a[1])")
        case "window-scale":
            player.windowScale(Double(a.first ?? "1") ?? 1); return IPCResponse(ok: true)
        case "render-ui":
            // Dev aid: render the current library screen + HUD offscreen to PNG (works with the screen locked).
            let dir = a.first ?? NSTemporaryDirectory()
            func save(_ v: some View, _ name: String, _ size: CGSize) {
                let r = ImageRenderer(content: v.frame(width: size.width, height: size.height).environmentObject(library).environment(\.offscreen, true))
                r.scale = 1
                if let img = r.nsImage, let t = img.tiffRepresentation, let b = NSBitmapImageRep(data: t), let png = b.representation(using: .png, properties: [:]) {
                    try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent(name))
                }
            }
            if a.count > 2 { library.hovered = library.home.latest.first { $0.Id == a[2] } }
            save(LibraryRoot(openFile: {}), a.count > 1 ? a[1] : "library.png", CGSize(width: 1440, height: 900))
            save(HUDView(m: hud.model).background(Color(red: 0.082, green: 0.071, blue: 0.059).opacity(0.92)), "hud.png", CGSize(width: 452, height: 340))
            return IPCResponse(ok: true, message: "已渲染到 \(dir)")
        case "rife-check":
            let why = Rife.prepare()
            return IPCResponse(ok: why == nil, error: why, message: why == nil ? "补帧就绪：系统补帧（VideoToolbox），VSScript \(Rife.vsscript ?? "?")" : nil)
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
