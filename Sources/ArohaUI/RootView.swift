import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// CONTRACT: the main window's content and the app's menu commands.
public struct RootView: View {
    public init() {
        ArtworkPipeline.setUp()
    }

    @AppStorage(SettingKey.posterDensity.rawValue) private var density = "regular"
    @AppStorage(SettingKey.showWatchedBadges.rawValue) private var watchedBadges = true

    public var body: some View {
        let app = AppState.shared
        let playingFullScreen = PlayerScreen.shouldPresentFullScreen
        ZStack {
            if ServerManager.shared.accounts.isEmpty {
                WelcomeView()
                    .disabled(playingFullScreen)
                    .allowsHitTesting(!playingFullScreen)
            } else {
                AppShell(app: app)
                    .disabled(playingFullScreen)
                    .allowsHitTesting(!playingFullScreen)
                    // Audio plays in the bar docked at the window's foot (the player's `MiniPlayerBar`).
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if PlayerScreen.shouldPresentMiniPlayer {
                            MiniPlayerBar().transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.snappy(duration: 0.25), value: PlayerScreen.shouldPresentMiniPlayer)
            }
            if playingFullScreen {
                PlayerScreen()
                    .transition(.opacity)
                    .zIndex(10)
            }
            ToastHost().zIndex(20)
        }
        .toolbar(.hidden, for: .windowToolbar)
        .background(Theme.background.ignoresSafeArea())
        .environment(\.dimens, Dimens(density: PosterDensity(rawValue: density) ?? .regular))
        .environment(\.showsWatchedBadges, watchedBadges)
        .frame(minWidth: 960, minHeight: 600)
        .background(WindowConfigurator())
        .onChange(of: playingFullScreen) { _, active in
            if active {
                NSApp.keyWindow?.makeFirstResponder(nil)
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
    }
}

/// Custom opaque sidebar + content navigation stack (replaces translucent `NavigationSplitView`).
struct AppShell: View {
    @Bindable var app: AppState
    @State private var isWindowFullscreen = false

    var body: some View {
        HStack(spacing: 0) {
            if app.sidebarVisible {
                SidebarView(app: app)
                    .frame(width: 232)
                    .transition(.move(edge: .leading))
                Rectangle()
                    .fill(Theme.divider)
                    .frame(width: 1)
                    .ignoresSafeArea()
            }

            NavigationStack(path: $app.path) {
                root
                    .modifier(FlexiblePage())
                    .safeAreaInset(edge: .top, spacing: 0) {
                        detailTopBar(showBack: false, overlay: false)
                    }
                    .navigationDestination(for: Route.self) { route in
                        if route.usesFullBleedHero {
                            destination(route)
                                .modifier(FlexiblePage())
                                .navigationBarBackButtonHidden(true)
                                .overlay(alignment: .top) {
                                    detailTopBar(showBack: true, overlay: true)
                                }
                        } else {
                            destination(route)
                                .modifier(FlexiblePage())
                                .navigationBarBackButtonHidden(true)
                                .safeAreaInset(edge: .top, spacing: 0) {
                                    detailTopBar(showBack: true, overlay: false)
                                }
                        }
                    }
            }
            .background(Theme.background.ignoresSafeArea())
        }
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.background.ignoresSafeArea())
        .task { await LibraryStore.shared.load() }
        .task(id: app.refreshTick) { if app.refreshTick > 0 { await LibraryStore.shared.load(force: true) } }
        .onChange(of: LibraryStore.shared.all.count) { applyStartPage() }
        .onChange(of: PluginHost.shared.sidebarPages.map(\.id)) { _, ids in
            if case .plugin(let id) = app.selection, !ids.contains(id) { app.selection = .home }
        }
        .onAppear {
            applyStartPage()
            ShellEventMonitor.install()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { note in
            if let w = note.object as? NSWindow, w === ShellEventMonitor.mainWindow {
                isWindowFullscreen = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { note in
            if let w = note.object as? NSWindow, w === ShellEventMonitor.mainWindow {
                isWindowFullscreen = false
            }
        }
        // Plugins ask the shell to show an item: `aroha.openItem` with `serverId`, `itemId`, optional `seasonId`.
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.openItem"))) { note in
            guard !PlayerModel.shared.isActive,
                  let info = note.userInfo, let serverId = info["serverId"] as? String, let itemId = info["itemId"] as? String
            else { return }
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.isVisible && $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            let stub = MediaItem(ref: ItemRef(serverId: serverId, itemId: itemId), kind: .unknown, title: "")
            app.push(.itemInSeason(stub, seasonId: info["seasonId"] as? String))
        }
    }

    /// Top breathing room + window drag region + optional expand-sidebar & back buttons.
    private func detailTopBar(showBack: Bool, overlay: Bool) -> some View {
        let needsTrafficLightClearance = !app.sidebarVisible && !isWindowFullscreen
        let leadingPad: CGFloat = needsTrafficLightClearance ? 84 : 20
        let height: CGFloat = overlay ? 54 : 38

        return ZStack(alignment: .leading) {
            WindowDragArea()
            HStack(spacing: 8) {
                if !app.sidebarVisible {
                    TopChromeButton(
                        symbol: "sidebar.left",
                        title: nil,
                        overMedia: overlay,
                        help: "显示边栏 (⌥⌘S)"
                    ) {
                        app.toggleSidebar()
                    }
                }
                if showBack {
                    TopChromeButton(
                        symbol: "chevron.left",
                        title: "返回",
                        overMedia: overlay,
                        help: "返回 (⌘[ 或 Esc)"
                    ) {
                        app.back()
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, leadingPad)
            .padding(.trailing, 20)
            .padding(.top, overlay ? 10 : 0)
        }
        .frame(height: height)
        .background(overlay ? Color.clear : Theme.background)
    }

    private func applyStartPage() {
        guard let id = app.pendingStartLibrary, let lib = LibraryStore.shared.library(id: id) else { return }
        app.pendingStartLibrary = nil
        app.selection = .library(lib)
    }

    @ViewBuilder private var root: some View {
        switch app.selection {
        case .home: HomeView()
        case .search: SearchView(app: app)
        case .library(let lib): LibraryRouter(library: lib).id(lib.id)
        case .liveTV(let serverId): LiveTVView(serverId: serverId).id(serverId)
        case .modules: ModulesPage()
        case .plugin(let id):
            if let page = PluginHost.shared.sidebarPages.first(where: { $0.id == id }) {
                page.content().id(id).navigationTitle(page.title)
            } else {
                HomeView()
            }
        }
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

private struct TopChromeButton: View {
    let symbol: String
    let title: String?
    let overMedia: Bool
    let help: String
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                if let title {
                    Text(title)
                        .font(.system(size: 12.5, weight: .medium))
                }
            }
            .foregroundStyle(overMedia ? Color(rgb: 0xF5F3EE) : Theme.onBackground)
            .padding(.horizontal, title == nil ? 0 : 11)
            .frame(minWidth: 30, minHeight: 30)
            .background {
                if overMedia {
                    Capsule()
                        .fill(Color(rgb: 0x0F101C, opacity: hovered ? 0.78 : 0.58))
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        .environment(\.colorScheme, .dark)
                } else {
                    Capsule()
                        .fill(hovered ? Theme.surfaceHover : Theme.surface.opacity(title == nil ? 0 : 0.85))
                        .overlay(
                            Capsule().strokeBorder(title == nil && !hovered ? Color.clear : Theme.outline, lineWidth: 1)
                        )
                }
            }
            .contentShape(Capsule())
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

/// Transparent title bar with full-size content under it; window remembers its frame.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        Task { @MainActor in
            guard let w = v.window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.isMovableByWindowBackground = false
            w.setFrameAutosaveName("ArohaMain")
            ShellEventMonitor.mainWindow = w
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            if let w = nsView.window {
                ShellEventMonitor.mainWindow = w
            }
        }
    }
}

/// Mouse button 4 ("back") and Escape key pop the navigation stack when browsing.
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
    public init() {}
    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("打开…") { openFile() }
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
            Button("快速搜索") { AppState.shared.focusSearch() }
                .keyboardShortcut("k", modifiers: .command)
            Button("返回") { AppState.shared.back() }
                .keyboardShortcut("[", modifiers: .command)
            Divider()
            Button("首页") { AppState.shared.selection = .home }
                .keyboardShortcut("1", modifiers: .command)
            Button("模块") { AppState.shared.selection = .modules }
                .keyboardShortcut("2", modifiers: .command)
        }
    }

    @MainActor private func openFile() {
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
