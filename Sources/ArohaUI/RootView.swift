import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// CONTRACT: the main window's content and the app's menu commands.
public struct RootView: View {
    /// Stop-on-quit can otherwise look like a return to the library while reports drain.
    public static func prepareForTermination() { YearReviewPresenter.isTerminating = true }

    public init() {
        ArtworkPipeline.setUp()
    }

    @AppStorage(SettingKey.posterDensity.rawValue) private var density = "regular"
    @AppStorage(SettingKey.showWatchedBadges.rawValue) private var watchedBadges = true
    @State private var reviews = YearReviewPresenter()

    public var body: some View {
        let _ = ThemeState.shared.accent
        let app = AppState.shared
        let playingFullScreen = PlayerScreen.shouldPresentFullScreen
        let hasServer = !ServerManager.shared.accounts.isEmpty
        let isWelcome = Entry.isWelcome(app.page, hasServer: hasServer, hasInstalledPages: PluginHost.shared.hasInstalledPages,
                                        isInside: app.isInside)
        ZStack {
            Group {
                if isWelcome { WelcomeView() } else { AppShell(app: app) }
            }
            .disabled(playingFullScreen)
            .allowsHitTesting(!playingFullScreen)
            // Audio plays in the bar docked at the window's foot (the player's `MiniPlayerBar`).
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if PlayerScreen.shouldPresentMiniPlayer {
                    MiniPlayerBar().transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy(duration: 0.25), value: PlayerScreen.shouldPresentMiniPlayer)
            if playingFullScreen {
                PlayerScreen()
                    .transition(.opacity)
                    .zIndex(10)
            }
            ForEach(PluginHost.shared.windowOverlays) { $0.content().zIndex(15) }
            ToastHost().zIndex(20)
        }
        .background(Theme.background.ignoresSafeArea())
        .tint(Theme.accent)
        .environment(\.dimens, Dimens(density: PosterDensity(rawValue: density) ?? .regular))
        .environment(\.showsWatchedBadges, watchedBadges)
        .frame(minWidth: 960, minHeight: 600)
        .background(WindowConfigurator(playingVideo: playingFullScreen, reviews: reviews))
        .modifier(YearReviewHost(presenter: reviews))
        .onOpenURL { url in
            if url.isFileURL {
                PlaybackLauncher.shared.playFile(url)
            } else if PluginHost.shared.urlHandlers.contains(where: { $0(url) }) {
                reviews.sheet = nil
                // The join window would wait unseen behind this sheet.
                app.addingServer = false
                // Whoever follows an invitation came for the film, not to sign in.
                app.isInside = true
            } else {
                app.openCatalog(url)
                if app.pendingCatalogPluginID != nil { reviews.sheet = nil }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in PlaybackLauncher.shared.playFile(url) }
            }
            return true
        }
        .sheet(isPresented: Binding(get: { app.addingServer }, set: { app.addingServer = $0 })) {
            AddServerSheet()
        }
        // The selection follows what is shown, so that the sidebar marks it.
        .onChange(of: app.page != app.selection, initial: true) { _, isElsewhere in if isElsewhere { app.selection = app.page } }
        .onChange(of: hasServer) { _, hasServer in if !hasServer { app.leaveServers() } }
        .onChange(of: isWelcome, initial: true) { _, isWelcome in if !isWelcome { app.isInside = true } }
    }
}

/// Native macOS `NavigationSplitView` (genuine traffic lights, resizable split divider, `.sidebarToggle` removed
/// so macOS 26 never draws an orphan Liquid Glass circle) + opaque `44pt` top titlebar clearance on root pages.
struct AppShell: View {
    @Bindable var app: AppState
    @State private var columnVisibility: NavigationSplitViewVisibility
    @State private var isWindowFullscreen = false

    init(app: AppState) {
        self.app = app
        _columnVisibility = State(initialValue: app.sidebarVisible ? .all : .detailOnly)
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(app: app, onToggleSidebar: toggleSidebarVisibility)
                .scrollContentBackground(.hidden)
                .background(Theme.sidebar.ignoresSafeArea())
                .modifier(RemoveSidebarToggle())
                .navigationSplitViewColumnWidth(min: 208, ideal: 232, max: 300)
        } detail: {
            NavigationStack(path: $app.path) {
                rootChromeWrapped
                    .modifier(FlexiblePage())
                    .ignoresSafeArea(.container, edges: .top)
                    .modifier(TransparentToolbarBackground())
                    .navigationDestination(for: Route.self) { route in
                        if route.usesFullBleedHero {
                            destination(route)
                                .modifier(FlexiblePage())
                                .overlay(alignment: .topLeading) {
                                    ShellBackButton { app.back() }
                                        .padding(.leading, columnVisibility == .detailOnly && !isWindowFullscreen ? 84 : 16)
                                        .padding(.top, 10)
                                }
                                .ignoresSafeArea(.container, edges: .top)
                                .modifier(TransparentToolbarBackground())
                        } else {
                            VStack(spacing: 0) {
                                opaqueTopBar(title: nil, showExpandButton: false, showHomeEdit: false)
                                destination(route)
                                    .modifier(FlexiblePage())
                                    .clipped()
                            }
                            .ignoresSafeArea(.container, edges: .top)
                            .modifier(TransparentToolbarBackground())
                        }
                    }
            }
            .background(Theme.background.ignoresSafeArea())
        }
        // The native navigation back item otherwise creates a full-width floating
        // toolbar over both columns in fullscreen, obscuring the search field.
        .toolbar(isWindowFullscreen ? .hidden : .automatic, for: .windowToolbar)
        .onChange(of: app.sidebarVisible) { _, visible in
            let target: NavigationSplitViewVisibility = visible ? .all : .detailOnly
            if columnVisibility != target {
                withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                    columnVisibility = target
                }
            }
        }
        .onChange(of: columnVisibility) { _, vis in
            let isShowing = vis != .detailOnly
            if app.sidebarVisible != isShowing {
                app.sidebarVisible = isShowing
            }
        }
        .onChange(of: app.selection) {
            Task { @MainActor in
                if let w = ShellEventMonitor.mainWindow { WindowConfigurator.configureChrome(on: w) }
            }
        }
        .onChange(of: app.path.count) {
            Task { @MainActor in
                if let w = ShellEventMonitor.mainWindow { WindowConfigurator.configureChrome(on: w) }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if let w = note.object as? NSWindow, w === ShellEventMonitor.mainWindow {
                isWindowFullscreen = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if let w = note.object as? NSWindow, w === ShellEventMonitor.mainWindow {
                isWindowFullscreen = false
                WindowChromeMetrics.shared.measure(window: w)
            }
        }
        .task { await LibraryStore.shared.load() }
        .task(id: app.refreshTick) { if app.refreshTick > 0 { await LibraryStore.shared.load(force: true) } }
        .onChange(of: LibraryStore.shared.all.count) { applyStartPage() }
        .onAppear {
            applyStartPage()
            ShellEventMonitor.install()
        }
        .onReceive(NotificationCenter.default.publisher(for: LibraryLocation.openRequest)) { note in
            // Music in the mini player leaves the window free.
            guard !PlayerScreen.shouldPresentFullScreen,
                  let info = note.userInfo, let serverId = info["serverId"] as? String, let itemId = info["itemId"] as? String
            else { return }
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            let stub = MediaItem(ref: ItemRef(serverId: serverId, itemId: itemId), kind: .unknown, title: "")
            app.push(.itemInSeason(stub, seasonId: info["seasonId"] as? String))
        }
    }

    private func toggleSidebarVisibility() {
        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
            columnVisibility = columnVisibility == .detailOnly ? .all : .detailOnly
        }
    }

    /// Root page strictly below an OpenAlice-style useful `44pt` top bar (`[● ● ●] | [◧] <Title> ... [Action]`)
    /// with a `1px Theme.divider` hairline and `.clipped()`, so headings and scrolling posters never collide with traffic lights.
    private var rootChromeWrapped: some View {
        VStack(spacing: 0) {
            opaqueTopBar(
                title: activeRootTitle,
                showExpandButton: columnVisibility == .detailOnly,
                showHomeEdit: app.page == .home && !ServerManager.shared.accounts.isEmpty
            )
            activeRootPage
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
                .clipped()
                .animation(.easeOut(duration: 0.14), value: app.page)
        }
        .navigationTitle("")
    }

    private var activeRootTitle: String {
        switch app.page {
        case .home: "首页"
        case .search: "搜索"
        case .library(let lib): lib.name
        case .liveTV: "直播"
        case .modules: "模块"
        case .plugin(let id):
            PluginHost.shared.sidebarPages.first(where: { $0.id == id })?.title ?? "Aroha"
        }
    }

    private func opaqueTopBar(title: String?, showExpandButton: Bool, showHomeEdit: Bool) -> some View {
        let metrics = WindowChromeMetrics.shared
        let barHeight = metrics.topBarHeight
        let verticalNudge: CGFloat = isWindowFullscreen ? 0 : (metrics.trafficLightCenterY - barHeight / 2)

        return ZStack(alignment: .leading) {
            WindowDragArea()
            HStack(spacing: 8) {
                if title == nil {
                    ShellBackButton { app.back() }
                }
                if showExpandButton {
                    SidebarToggleButton(help: "显示边栏 (⌥⌘S)", action: toggleSidebarVisibility)
                }
                if let title {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                }
                if showHomeEdit, HomeModel.shared.showingRefreshIndicator, HomeModel.shared.everLoaded {
                    ProgressView().controlSize(.mini)
                }
                Spacer(minLength: 12)
                if showHomeEdit {
                    HomeEditButton()
                }
            }
            .padding(.leading, columnVisibility == .detailOnly && !isWindowFullscreen ? 84 : 16)
            .padding(.trailing, 18)
            .offset(y: verticalNudge)
        }
        .frame(height: barHeight)
        .frame(maxWidth: .infinity)
        .background(Theme.background)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)
        }
    }

    /// Renders ONLY the active page (zero offscreen GPU scrollviews; `HomeModel.shared` and `BangumiStore.shared`
    /// stay hot in memory for instant <16ms switching and 120fps scrolling).
    @ViewBuilder
    private var activeRootPage: some View {
        switch app.page {
        case .home:
            Group {
                if ServerManager.shared.accounts.isEmpty { HomeWithoutServer() } else { HomeView() }
            }
            .navigationTitle("")
            .transition(.opacity)
        case .search:
            SearchView(app: app)
                .navigationTitle("")
                .transition(.opacity)
        case .library(let lib):
            LibraryRouter(library: lib)
                .id(lib.id)
                .navigationTitle("")
                .transition(.opacity)
        case .liveTV(let serverId):
            LiveTVView(serverId: serverId)
                .id(serverId)
                .navigationTitle("")
                .transition(.opacity)
        case .modules:
            ModulesPage()
                .navigationTitle("")
                .transition(.opacity)
        case .plugin(let id):
            if let page = PluginHost.shared.sidebarPages.first(where: { $0.id == id }) {
                page.content()
                    .environment(\.pageRefresh, app.refreshTick)
                    .environment(\.pageCovered, !app.path.isEmpty || PlayerScreen.shouldPresentFullScreen)
                    .id(id)
                    .navigationTitle("")
                    .transition(.opacity)
            }
        }
    }

    private func applyStartPage() {
        guard let id = app.pendingStartLibrary, let lib = LibraryStore.shared.library(id: id) else { return }
        app.pendingStartLibrary = nil
        app.selection = .library(lib)
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .item(let item): DetailView(item: item).id(item.id)
        case .itemInSeason(let item, let seasonId): DetailView(item: item, seasonId: seasonId).id("\(item.id)#\(seasonId ?? "")")
        case .library(let lib): LibraryRouter(library: lib)
        case .person(let serverId, let person): PersonView(serverId: serverId, person: person)
        case .album(let album): AlbumView(album: album)
        case .artist(let artist): ArtistView(artist: artist)
        case .section(let section): SectionGridView(section: section)
        }
    }
}

/// Understated flat monochrome sidebar toggle button (`28×28`), matching Aroha's minimalist aesthetic instead of
/// macOS 26's orphan floating Liquid Glass toolbar circle.
struct SidebarToggleButton: View {
    let help: String
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "sidebar.leading")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(hovered ? Theme.onBackground : Theme.secondaryText)
                .frame(width: 28, height: 28)
                .background(
                    hovered ? Theme.surfaceHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .help(help)
    }
}

/// Draggable titlebar strip: single drag moves the window, double-click zooms.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// Removes `NavigationSplitView`'s automatic `.sidebarToggle` toolbar button on macOS 15+ (avoids macOS 26 orphan Liquid Glass circle).
private struct RemoveSidebarToggle: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbar(removing: .sidebarToggle)
        } else {
            content
        }
    }
}

/// Route navigation stays inside the detail column. A native toolbar would span the sidebar as well.
private struct TransparentToolbarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .navigationBarBackButtonHidden()
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .toolbar(removing: .title)
        } else {
            content.navigationBarBackButtonHidden().toolbarBackground(.hidden, for: .windowToolbar)
        }
    }
}

/// Pages size some content from their own width (grids, detail layouts): a flexible frame with no minimum keeps
/// that out of parent layout sizing loops.
struct FlexiblePage: ViewModifier {
    func body(content: Content) -> some View {
        content.frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Bottom toast from `PluginHost.shared.toast`, dismissed after a moment.
struct ToastHost: View {
    var body: some View {
        let message = PluginHost.shared.toast
        VStack {
            Spacer()
            if let message {
                ToastView(message)
                    .padding(.bottom, 28)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .onTapGesture { PluginHost.shared.toast = nil }
            }
        }
        .frame(maxWidth: .infinity)
        .allowsHitTesting(message != nil)
        .animation(.snappy(duration: 0.25), value: message)
        .task(id: message) {
            guard message != nil else { return }
            try? await Task.sleep(for: .seconds(2.8))
            if !Task.isCancelled { PluginHost.shared.toast = nil }
        }
    }
}

/// Live macOS window traffic-light centerline measurement so `[◧]` and page titles align pixel-for-pixel with
/// `standardWindowButton(.closeButton)` across macOS 14, 15, and 26.
@MainActor @Observable
final class WindowChromeMetrics {
    static let shared = WindowChromeMetrics()

    /// Distance from the top edge of the window to the vertical center (`midY`) of the red close button.
    var trafficLightCenterY: CGFloat = 17

    /// Top bar height (`>= 36pt`) sized so both the traffic lights and `[◧] Title` sit dead-center inside it.
    var topBarHeight: CGFloat {
        max(36, (trafficLightCenterY * 2).rounded())
    }

    private init() {}

    func measure(window: NSWindow) {
        guard !window.styleMask.contains(.fullScreen),
              let closeBtn = window.standardWindowButton(.closeButton),
              !closeBtn.isHidden,
              closeBtn.bounds.height > 0
        else { return }
        let rectInWindow = closeBtn.convert(closeBtn.bounds, to: nil)
        let centerFromTop = window.frame.height - rectInWindow.midY
        guard centerFromTop >= 12, centerFromTop <= 32 else { return }
        if abs(trafficLightCenterY - centerFromTop) > 0.25 {
            trafficLightCenterY = centerFromTop
        }
    }
}

/// Transparent title bar with full-size content under it; window remembers its frame and keeps traffic lights visible.
struct WindowConfigurator: NSViewRepresentable {
    let playingVideo: Bool
    let reviews: YearReviewPresenter

    func makeNSView(context: Context) -> WindowObserver {
        let view = WindowObserver()
        view.reviews = reviews
        return view
    }

    func updateNSView(_ view: WindowObserver, context: Context) {
        view.playingVideo = playingVideo
        view.scheduleUpdate()
    }

    /// Lives with the window, including the time after PlayerScreen has disappeared
    /// while AppKit is still completing a full-screen transition.
    final class WindowObserver: NSView {
        private struct Snapshot {
            let frame: NSRect
            let fullscreen: Bool
            let toolbarVisible: Bool?
        }

        var playingVideo = false
        weak var reviews: YearReviewPresenter?
        private var snapshot: Snapshot?
        private var transitioning = false
        private var updatePending = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self)
            reviews?.window = window
            guard let window else { return }
            Task { @MainActor [weak self] in self?.reviews?.considerInvitation() }
            ShellEventMonitor.mainWindow = window
            window.setFrameAutosaveName("ArohaMain")
            for name in [NSWindow.willEnterFullScreenNotification, NSWindow.willExitFullScreenNotification] {
                center.addObserver(self, selector: #selector(willTransition), name: name, object: window)
            }
            for name in [NSWindow.didEnterFullScreenNotification, NSWindow.didExitFullScreenNotification] {
                center.addObserver(self, selector: #selector(didTransition), name: name, object: window)
            }
            scheduleUpdate()
        }

        @objc private func willTransition(_ note: Notification) {
            transitioning = true
        }

        @objc private func didTransition(_ note: Notification) {
            transitioning = false
            scheduleUpdate()
        }

        func scheduleUpdate() {
            guard !updatePending else { return }
            updatePending = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.updatePending = false
                self.applyWindowState()
            }
        }

        private func applyWindowState() {
            guard let window, !transitioning else { return }
            WindowConfigurator.configureChrome(on: window)
            let fullscreen = window.styleMask.contains(.fullScreen)
            if playingVideo {
                if snapshot == nil {
                    snapshot = Snapshot(frame: window.frame, fullscreen: fullscreen, toolbarVisible: window.toolbar?.isVisible)
                    window.makeFirstResponder(nil)
                }
                if window.toolbar?.isVisible == true { window.toolbar?.isVisible = false }
                return
            }

            if let snapshot {
                if fullscreen != snapshot.fullscreen {
                    window.toggleFullScreen(nil)
                    return // Finish from didEnter/Exit, never setFrame during a Space transition.
                }
                self.snapshot = nil
                if let visible = snapshot.toolbarVisible, window.toolbar?.isVisible != visible {
                    window.toolbar?.isVisible = visible
                }
                // Do not strand the window on an external screen that was unplugged during playback.
                if !fullscreen, window.frame != snapshot.frame,
                   let screen = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: snapshot.frame.midX, y: snapshot.frame.midY)) }) {
                    window.setFrame(window.constrainFrameRect(snapshot.frame, to: screen), display: true)
                }
            }
            WindowConfigurator.restoreTrafficLights(on: window)
            WindowChromeMetrics.shared.measure(window: window)
        }
    }

    @MainActor
    static func configureChrome(on window: NSWindow) {
        if !window.titlebarAppearsTransparent { window.titlebarAppearsTransparent = true }
        if window.titleVisibility != .hidden { window.titleVisibility = .hidden }
        if !window.styleMask.contains(.fullSizeContentView) { window.styleMask.insert(.fullSizeContentView) }
        if window.isMovableByWindowBackground { window.isMovableByWindowBackground = false }
    }

    @MainActor
    static func restoreTrafficLights(on window: NSWindow) {
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            if let button = window.standardWindowButton(kind) {
                button.isHidden = false
                button.alphaValue = 1
            }
        }
    }
}

/// Mouse button 4 ("back"), `⌘K`/`⌘F` global search focus, and Escape key navigation when browsing.
@MainActor
enum ShellEventMonitor {
    static weak var mainWindow: NSWindow?
    private static var mouseMonitor: Any?
    private static var keyMonitor: Any?

    static func install() {
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
                if event.buttonNumber == 3 {
                    let handled = MainActor.assumeIsolated { () -> Bool in
                        guard !PlayerScreen.shouldPresentFullScreen else { return false }
                        if let main = mainWindow, event.window !== main { return false }
                        guard !AppState.shared.path.isEmpty else { return false }
                        AppState.shared.back()
                        return true
                    }
                    if handled { return nil }
                }
                return event
            }
        }
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
                let handled = MainActor.assumeIsolated { () -> Bool in
                    guard !PlayerScreen.shouldPresentFullScreen else { return false }
                    guard let win = event.window else { return false }
                    if let main = mainWindow, win !== main { return false }
                    guard win.attachedSheet == nil else { return false }

                    let mods = event.modifierFlags.intersection([.command, .shift, .option, .control])
                    // ⌘K / ⌘F reliably focus the sidebar search field immediately without jumping to a blank page.
                    if mods == .command,
                       let chars = event.charactersIgnoringModifiers?.lowercased(),
                       chars == "k" || chars == "f" {
                        AppState.shared.focusSearch()
                        return true
                    }
                    if win.firstResponder is NSText { return false }

                    // Escape pops navigation stack when on a pushed page, or exits Search back to previous tab.
                    if event.keyCode == 53, mods.isEmpty {
                        if !AppState.shared.path.isEmpty {
                            AppState.shared.back()
                            return true
                        } else if AppState.shared.selection == .search {
                            AppState.shared.exitSearch()
                            return true
                        }
                    }
                    return false
                }
                return handled ? nil : event
            }
        }
    }
}

public struct ArohaCommands: Commands {
    @FocusedValue(\.yearReviewPresenter) private var reviews

    public init() {}
    public var body: some Commands {
        CommandGroup(before: .appSettings) {
            Button("年度回顾…") { reviews?.openFromMenu() }
                .disabled(reviews == nil || reviews?.sheet != nil || AppState.shared.addingServer)
        }
        CommandGroup(after: .newItem) {
            Button("打开…") { Self.openFile() }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(after: .sidebar) {
            Button("切换边栏") { AppState.shared.toggleSidebar() }
                .keyboardShortcut("s", modifiers: [.command, .option])
            Divider()
            Button("刷新") { AppState.shared.refresh() }
                .keyboardShortcut("r", modifiers: .command)
            Button("搜索") { AppState.shared.focusSearch() }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(ServerManager.shared.accounts.isEmpty)
            Button("快速搜索") { AppState.shared.focusSearch() }
                .keyboardShortcut("k", modifiers: .command)
                .disabled(ServerManager.shared.accounts.isEmpty)
            Button("返回") { AppState.shared.back() }
                .keyboardShortcut("[", modifiers: .command)
            Divider()
            Button("首页") { AppState.shared.selection = .home }
                .keyboardShortcut("1", modifiers: .command)
            Button("模块") {
                AppState.shared.path = []
                AppState.shared.selection = .modules
            }
                .keyboardShortcut("2", modifiers: .command)
        }
    }

    @MainActor static func openFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.movie, .video, .audio, .mpeg4Movie, .quickTimeMovie, .avi, .data]
        panel.message = "选择要播放的视频或音频文件"
        panel.prompt = "播放"
        if panel.runModal() == .OK, let url = panel.url {
            PlaybackLauncher.shared.playFile(url)
        }
    }
}

/// Settings window content (⌘,).
public struct SettingsRootView: View {
    public init() {}
    public var body: some View { SettingsWindow() }
}
