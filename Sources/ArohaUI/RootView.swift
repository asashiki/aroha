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
        let _ = ThemeState.shared.accent
        let app = AppState.shared
        let playingFullScreen = PlayerScreen.shouldPresentFullScreen
        ZStack {
            if ServerManager.shared.accounts.isEmpty {
                WelcomeView()
                    .disabled(playingFullScreen)
                    .allowsHitTesting(!playingFullScreen)
                    .toolbar(playingFullScreen ? .hidden : .automatic, for: .windowToolbar)
            } else {
                AppShell(app: app)
                    .disabled(playingFullScreen)
                    .allowsHitTesting(!playingFullScreen)
                    // Only hide the native split-view toolbar while full-screen video is active.
                    .toolbar(playingFullScreen ? .hidden : .automatic, for: .windowToolbar)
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
        .background(Theme.background.ignoresSafeArea())
        .environment(\.dimens, Dimens(density: PosterDensity(rawValue: density) ?? .regular))
        .environment(\.showsWatchedBadges, watchedBadges)
        .frame(minWidth: 960, minHeight: 600)
        .background(WindowConfigurator())
        .onChange(of: playingFullScreen) { _, active in
            if active {
                NSApp.keyWindow?.makeFirstResponder(nil)
            }
            if let w = ShellEventMonitor.mainWindow {
                WindowConfigurator.configureChrome(on: w)
                if !active {
                    WindowConfigurator.restoreTrafficLights(on: w)
                }
            }
            // SwiftUI's `.toolbar(.hidden, for: .windowToolbar)` can reset `titleVisibility` on the next runloop turn.
            Task { @MainActor in
                if let w = ShellEventMonitor.mainWindow {
                    WindowConfigurator.configureChrome(on: w)
                    if !PlayerScreen.shouldPresentFullScreen {
                        WindowConfigurator.restoreTrafficLights(on: w)
                    }
                }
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

/// Native macOS `NavigationSplitView` (genuine traffic lights, native sidebar toggle/resize) +
/// persistent top-level tab stack (0ms tab switching with 160ms fade).
struct AppShell: View {
    @Bindable var app: AppState
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(app: app)
                .navigationSplitViewColumnWidth(min: 190, ideal: 232, max: 300)
                .scrollContentBackground(.hidden)
                .background(Theme.sidebar.ignoresSafeArea())
        } detail: {
            NavigationStack(path: $app.path) {
                PersistentRootContainer(app: app)
                    .modifier(FlexiblePage())
                    .modifier(TransparentToolbarBackground())
                    .navigationDestination(for: Route.self) { route in
                        if route.usesFullBleedHero {
                            destination(route)
                                .modifier(FlexiblePage())
                                .ignoresSafeArea(.container, edges: .top)
                                .modifier(TransparentToolbarBackground())
                        } else {
                            destination(route)
                                .modifier(FlexiblePage())
                                .modifier(TransparentToolbarBackground())
                        }
                    }
            }
            .background(Theme.background.ignoresSafeArea())
        }
        .onChange(of: app.sidebarVisible) { _, visible in
            let target: NavigationSplitViewVisibility = visible ? .all : .detailOnly
            if columnVisibility != target {
                columnVisibility = target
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

/// Keeps top-level tabs (`首页`, `模块`, and active plugin pages like `追番`) alive in a persistent `ZStack`
/// so switching between them is instant (0ms rebuild, preserved scroll & decoded artwork) with a smooth 160ms fade.
private struct PersistentRootContainer: View {
    @Bindable var app: AppState

    var body: some View {
        let pluginPages = PluginHost.shared.sidebarPages
        ZStack {
            persistentTab(active: app.selection == .home) {
                HomeView()
            }
            persistentTab(active: app.selection == .modules) {
                ModulesPage()
            }
            ForEach(pluginPages) { page in
                persistentTab(active: app.selection == .plugin(page.id)) {
                    page.content()
                        .id(page.id)
                }
            }

            if case .search = app.selection {
                SearchView(app: app)
                    .transition(.opacity)
                    .zIndex(2)
            } else if case .library(let lib) = app.selection {
                LibraryRouter(library: lib)
                    .id(lib.id)
                    .transition(.opacity)
                    .zIndex(2)
            } else if case .liveTV(let serverId) = app.selection {
                LiveTVView(serverId: serverId)
                    .id(serverId)
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeOut(duration: 0.16), value: app.selection)
        .navigationTitle("")
    }

    @ViewBuilder
    private func persistentTab<Content: View>(active: Bool, @ViewBuilder content: () -> Content) -> some View {
        content()
            .navigationTitle("")
            .opacity(active ? 1 : 0)
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .zIndex(active ? 1 : 0)
    }
}

/// Keeps the unified window toolbar background transparent and suppresses stale toolbar title text across macOS 14 & 15+.
private struct TransparentToolbarBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .toolbar(removing: .title)
        } else {
            content.toolbarBackground(.hidden, for: .windowToolbar)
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

/// Transparent title bar with full-size content under it; window remembers its frame and keeps traffic lights visible.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        Task { @MainActor in
            guard let w = v.window else { return }
            Self.configureChrome(on: w)
            w.setFrameAutosaveName("ArohaMain")
            Self.restoreTrafficLights(on: w)
            ShellEventMonitor.mainWindow = w
        }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        Task { @MainActor in
            guard let w = nsView.window else { return }
            ShellEventMonitor.mainWindow = w
            Self.configureChrome(on: w)
            if !PlayerScreen.shouldPresentFullScreen {
                Self.restoreTrafficLights(on: w)
            }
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
    public init() {}
    public var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("打开…") { openFile() }
                .keyboardShortcut("o", modifiers: .command)
        }
        CommandGroup(after: .sidebar) {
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
