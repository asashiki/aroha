import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK
import ArohaTogether
import SwiftUI
import UniformTypeIdentifiers

/// What the bottom bar and the panel above it lead to.
enum Place: Hashable {
    case page(PhoneModules.Page), search

    static let home = Place.page(.home)
}

/// Pages that open over the one the bottom bar leads to.
enum Route: Hashable {
    case show(MediaItem, season: String? = nil)
    case library(Library)
    case items(String, [MediaItem])
    case resume
}

@MainActor @Observable
final class Shell {
    static let shared = Shell()

    private(set) var place: Place
    /// The pages before this one, which isn't in the bar.
    private(set) var trail: [Place] = []
    var path: [Route] = [] { didSet { isTucked = false } }
    var message: String?
    var addsServer = false
    var picksFile = false
    /// A file outside the app that it may read, until the next one is opened.
    @ObservationIgnored private var borrowed: URL?

    // The panel that is pulled up from the bottom bar.
    enum Panel: Hashable { case module(PhoneModules.Module), install(CatalogPlugin), service(AIService.Use), editHome, editLibraries }
    /// 0: only the bar, 1: the pages, 2: everything.
    var level = 0
    /// What slid over the list of the modules.
    private(set) var panel: Panel?
    /// It was opened from a page, so that there is no list to go back to.
    private(set) var isPanelAlone = false
    /// Reading on hides the bar, turning back shows it.
    private(set) var isTucked = false
    /// A picture fills the phone.
    var isPosing = false
    @ObservationIgnored private var scrolled = 0.0

    var isWide: Bool { PhoneModules.shared.window.isWide }
    /// How much further in the pages begin, beside the bar of a wide window.
    var inset: Double { isWide ? 84 : 0 }
    /// Below the end of a page, for the bar at the foot of a phone.
    var end: Double { isWide ? 36 : 110 }

    // The recommendations on the home page.
    var showsFeed: Bool { didSet { store("home.feed", showsFeed) } }
    var feedMoves: Bool { didSet { store("home.feedMoves", feedMoves) } }
    var takesColor: Bool { didSet { store("home.takesColor", takesColor) } }

    private init() {
        let defaults = UserDefaults.standard
        // A launch argument arrives as text, which `bool(forKey:)` understands.
        func flag(_ key: String) -> Bool { defaults.object(forKey: key) == nil || defaults.bool(forKey: key) }
        showsFeed = flag("home.feed")
        feedMoves = flag("home.feedMoves")
        takesColor = flag("home.takesColor")
        place = .page(PhoneModules.shared.bar.first ?? .home)
    }

    private func store(_ key: String, _ value: Bool) { UserDefaults.standard.set(value, forKey: key) }

    // MARK: Pages

    func go(_ place: Place) {
        close()
        guard place != self.place else { return path = [] }
        if case .page(let page) = place, PhoneModules.shared.bar.contains(page) { trail = [] } else { trail.append(self.place) }
        turn(to: place)
    }

    func goBack() { if let last = trail.popLast() { turn(to: last) } }

    private func turn(to place: Place) {
        self.place = place
        path = []
        scrolled = 0
    }

    /// `y`: how far the page is scrolled.
    func scrolled(to y: Double) {
        guard abs(y - scrolled) >= 6 else { return }
        let isTucked = y > scrolled && y > 60
        scrolled = y
        if isTucked != self.isTucked { withAnimation(Self.barSpring) { self.isTucked = isTucked } }
    }

    // MARK: Modules

    func set(_ module: PhoneModules.Module, on isOn: Bool) {
        withAnimation(Motion.edit) { PhoneModules.shared.set(module, on: isOn) }
        trail.removeAll { $0 == .page(.module(module)) && !isOn }
        if !isOn, place == .page(.module(module)) {
            trail = []
            turn(to: .home)
        }
    }

    /// Over the list of the modules, or by itself from a page.
    func open(_ panel: Panel) {
        guard level == 0 else { return withAnimation(Self.panelSpring) { self.panel = panel } }
        (self.panel, isPanelAlone) = (panel, true)
        level = 1
    }

    func closePanel() { withAnimation(Self.panelSpring) { panel = nil } }
    func close() { if level != 0 { level = 0 } }
    /// The bar is closed, and nothing of the panel is seen any more.
    func forgetPanel() { (panel, isPanelAlone) = (nil, false) }

    static let panelSpring = Animation.interpolatingSpring(stiffness: 280, damping: 33)
    static let drawerSpring = Animation.interpolatingSpring(stiffness: 250, damping: 31)
    static let barSpring = Animation.spring(response: 0.38, dampingFraction: 0.86)

    // MARK: Opening

    func open(_ item: MediaItem) {
        switch item.kind {
        case .episode:
            guard let id = item.seriesId else { return play(item) }
            var show = MediaItem(ref: ItemRef(serverId: item.ref.serverId, itemId: id), kind: .series, title: item.seriesTitle ?? item.title)
            show.images = item.imageFallbackTags
            path.append(.show(show))
        case .series, .season, .movie: path.append(.show(item))
        case .collection, .folder, .playlist:
            let library = Library(serverId: item.ref.serverId, itemId: item.ref.itemId, name: item.title, collectionType: nil, imageTag: nil)
            path.append(.library(library))
        case .video, .musicVideo, .recording, .liveChannel: play(item)
        default: message = "手机版还不能打开这个"
        }
    }

    func play(_ item: MediaItem, resume: Bool? = nil) {
        Task { await Actions.play(item, resume: resume, copy: DownloadsStore.shared.file(of: item.ref)) }
    }

    func play(file url: URL) {
        borrow(url)
        PlaybackLauncher.shared.playFile(url)
        PlayerModel.shared.bringForward()
    }

    func borrow(_ url: URL) {
        borrowed?.stopAccessingSecurityScopedResource()
        borrowed = url.startAccessingSecurityScopedResource() ? url : nil
    }

    /// The system knows few of them by itself.
    static let films: [UTType] = [.movie, .video] + ["mkv", "webm", "ts", "m2ts", "flv", "wmv", "avi", "rmvb", "ogm"].compactMap { UTType(filenameExtension: $0) }
}

extension Library {
    var holdsFilms: Bool { !["music", "livetv", "playlists", "books", "photos"].contains(collectionType ?? "") }
}

extension View {
    /// For what a page scrolls: the bottom bar goes and comes with it. A page that lies over another has no bar.
    func tucksBar(_ hasBar: Bool = true) -> some View {
        onGeometryChange(for: Double.self) { -$0.frame(in: .scrollView).minY } action: { if hasBar { Shell.shared.scrolled(to: $0) } }
    }
    /// What goes up to the edge of the window leaves it out.
    func besideBar() -> some View { padding(.leading, Shell.shared.inset) }
}

struct RootView: View {
    private var shell: Shell { .shared }
    private var player: PlayerModel { .shared }
    /// The film covers the pages, unless it plays in the small window.
    private var isCovered: Bool { player.isActive && !player.isPictureInPicture }

    var body: some View {
        ZStack {
            Pages().environment(\.isCovered, isCovered)
            if player.isActive {
                PlayerPage().transition(.opacity)
            }
            TogetherLayer()
            MessageLabel()
        }
        .background(Theme.background.ignoresSafeArea())
        .background { SystemTranslationHost() }
        .animation(Motion.chrome, value: isCovered)
        .onChange(of: isCovered) { _, isCovered in Rotation.turn(wide: isCovered) }
        .task(id: ServerManager.shared.accounts.map(\.id)) { await LibraryStore.shared.load() }
        .onChange(of: PluginHost.shared.toast) { _, toast in
            guard let toast else { return }
            shell.message = toast
            PluginHost.shared.toast = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: LibraryLocation.openRequest)) { note in
            guard let info = note.userInfo, let server = info["serverId"] as? String, let item = info["itemId"] as? String else { return }
            shell.path.append(.show(MediaItem(ref: ItemRef(serverId: server, itemId: item), kind: .unknown, title: ""), season: info["seasonId"] as? String))
        }
    }
}

extension EnvironmentValues {
    /// The player lies over the pages.
    @Entry var isCovered = false
}

/// The pages and the bottom bar. They keep their upright size while a film turns the phone, instead of being laid out for
/// a shape nobody sees.
private struct Pages: View {
    @Bindable private var shell = Shell.shared
    @Environment(\.isCovered) private var isCovered
    @State private var upright = CGSize.zero
    @Namespace private var zoom

    var body: some View {
        GeometryReader { space in
            let isKept = isCovered && !Rotation.isFree && upright != .zero, insets = space.safeAreaInsets
            let window = PhoneModules.Window(width: space.size.width + insets.leading + insets.trailing, height: space.size.height + insets.top + insets.bottom)
            ZStack(alignment: .bottom) {
                NavigationStack(path: $shell.path) {
                    page
                        .toolbar(.hidden, for: .navigationBar)
                        .navigationDestination(for: Route.self) { route in
                            destination(route).toolbar(.hidden, for: .navigationBar).background(SwipeBack())
                        }
                }
                .environment(\.zoomSpace, zoom)
                .tellsWindowButtons()
                // Another bar, not the same one on its way to the other side.
                Dock(isWide: shell.isWide).id(shell.isWide)
            }
            .frame(width: isKept ? upright.width : space.size.width, height: isKept ? upright.height : space.size.height)
            .onChange(of: window, initial: true) { _, window in
                if window.isWide != shell.isWide {
                    shell.level = 0
                    shell.forgetPanel()
                }
                PhoneModules.shared.window = window
                Rotation.fit(isWide: window.isWide)
            }
            .onChange(of: space.size, initial: true) { _, size in
                if !isCovered, size.height > size.width || Rotation.isFree { upright = size }
            }
        }
        .opacity(isCovered ? 0 : 1)
        .allowsHitTesting(!isCovered)
        .accessibilityHidden(isCovered)
        .ignoresSafeArea(.keyboard)
        .sheet(isPresented: $shell.addsServer) {
            NavigationStack {
                SignInPage()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { shell.addsServer = false } } }
            }
            .tint(Theme.accent).preferredColorScheme(.dark)
        }
        .fileImporter(isPresented: $shell.picksFile, allowedContentTypes: Shell.films) { result in
            switch result {
            case .success(let url): shell.play(file: url)
            case .failure(let error): shell.message = "打不开：\(error.localizedDescription)"
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch shell.place {
        case .page(.home): HomePage()
        case .page(.libraries): LibrariesPage()
        case .page(.settings): SettingsPage()
        case .page(.module(.watching)): WatchingPage()
        case .page(.module(.favorites)): FavoritesPage()
        case .page(.module(.downloads)): DownloadsPage()
        // It has no page.
        case .page(.module(.danmaku)), .page(.module(.together)): HomePage()
        case .page(.module(.script(let id))): ScriptModulePage(id: id).id(id)
        case .search: SearchPage()
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .show(let item, let season): ShowPage(item: item, season: season).zoomed(from: item.id, in: zoom)
        case .library(let library): LibraryPage(library: library)
        case .items(let title, let items): ItemsPage(title: title, items: items)
        case .resume: ResumePage()
        }
    }
}

extension EnvironmentValues {
    @Entry var zoomSpace: Namespace.ID?
}

extension View {
    /// A page grows out of the picture that was touched.
    @ViewBuilder func zoomed(from id: String, in space: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) { navigationTransition(.zoom(sourceID: id, in: space)) } else { self }
    }

    @ViewBuilder func zoomSource(_ id: String, in space: Namespace.ID?) -> some View {
        if #available(iOS 18.0, *), let space { matchedTransitionSource(id: id, in: space) } else { self }
    }
}

/// Swiping back from the edge, which UIKit turns off together with the navigation bar.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    func updateUIViewController(_ controller: Controller, context: Context) {}

    final class Controller: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            navigationController?.interactivePopGestureRecognizer?.delegate = self
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { (navigationController?.viewControllers.count ?? 0) > 1 }
    }
}

/// Short messages, above the bottom bar.
private struct MessageLabel: View {
    private var shell: Shell { .shared }

    var body: some View {
        VStack {
            Spacer()
            if let message = shell.message {
                Text(message)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.Panel.text)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 18).padding(.vertical, 11)
                    .glass(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .padding(.horizontal, 24)
                    .transition(.opacity.combined(with: .offset(y: 14)))
                    .id(message)
            }
        }
        // Above the way back to a film that is watched together.
        .padding(.bottom, (shell.isWide ? 40 : 96) + (TogetherRoom.shared.showsBar ? 44 : 0))
        .allowsHitTesting(false)
        .animation(Motion.toast, value: shell.message)
        .task(id: shell.message) {
            guard shell.message != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { shell.message = nil }
        }
    }
}
