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
        ZStack {
            if ServerManager.shared.accounts.isEmpty {
                WelcomeView()
            } else {
                AppShell(app: app)
                    // The full-window player has its own top bar: no split-view toolbar (sidebar toggle, Back) over it.
                    .toolbar(PlayerScreen.shouldPresentFullScreen ? .hidden : .automatic, for: .windowToolbar)
                    // Audio plays in the bar docked at the window's foot (the player's `MiniPlayerBar`).
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if PlayerScreen.shouldPresentMiniPlayer {
                            MiniPlayerBar().transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    .animation(.snappy(duration: 0.25), value: PlayerScreen.shouldPresentMiniPlayer)
            }
            if PlayerScreen.shouldPresentFullScreen {
                PlayerScreen()
                    .transition(.opacity)
                    .zIndex(10)
            }
            ToastHost().zIndex(20)
        }
        .environment(\.dimens, Dimens(density: PosterDensity(rawValue: density) ?? .regular))
        .environment(\.showsWatchedBadges, watchedBadges)
        .frame(minWidth: 960, minHeight: 600)
        .background(WindowConfigurator())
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

/// Sidebar + detail stack.
struct AppShell: View {
    @Bindable var app: AppState

    var body: some View {
        NavigationSplitView {
            SidebarView(app: app)
                .navigationSplitViewColumnWidth(min: 180, ideal: 230, max: 320)
        } detail: {
            NavigationStack(path: $app.path) {
                root
                    .modifier(FlexiblePage())
                    // Root pages have no Back button: their content starts high under the transparent title bar (v1).
                    .ignoresSafeArea(.container, edges: .top)
                    .contentMargins(.top, 16, for: .scrollContent)
                    .navigationDestination(for: Route.self) { route in
                        destination(route).modifier(FlexiblePage())
                    }
            }
            .background(Theme.background)
        }
        .task { await LibraryStore.shared.load() }
        .task(id: app.refreshTick) { if app.refreshTick > 0 { await LibraryStore.shared.load(force: true) } }
        .onChange(of: LibraryStore.shared.all.count) { applyStartPage() }
        .onChange(of: PluginHost.shared.sidebarPages.map(\.id)) { _, ids in
            if case .plugin(let id) = app.selection, !ids.contains(id) { app.selection = .home }
        }
        .onAppear { applyStartPage(); MouseBack.install() }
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

/// Pages size some content from their own width (grids, the detail columns): a flexible frame with no minimum keeps
/// that out of the split view's column minimum, which would otherwise feed back into the width (a layout loop).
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

/// Transparent title bar with content under it (v1 look), window remembers its frame.
struct WindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async {
            guard let w = v.window else { return }
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.styleMask.insert(.fullSizeContentView)
            w.isMovableByWindowBackground = false
            w.setFrameAutosaveName("ArohaMain")
        }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Mouse button 4 ("back") pops the stack.
@MainActor
enum MouseBack {
    private static var monitor: Any?
    static func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .otherMouseDown) { event in
            if event.buttonNumber == 3 {
                MainActor.assumeIsolated {
                    if !PlayerModel.shared.isActive { AppState.shared.back() }
                }
                return nil
            }
            return event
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
