import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import SwiftUI
import UniformTypeIdentifiers

/// A page the bottom bar can lead to.
enum Place: Hashable {
    case home, watching, libraries, favorites, downloads, search
    /// `Library.id`
    case library(String)

    var id: String {
        switch self {
        case .home: "home"
        case .watching: "watching"
        case .libraries: "libraries"
        case .favorites: "favorites"
        case .downloads: "downloads"
        case .search: "search"
        case .library(let id): "library:" + id
        }
    }

    init?(id: String) {
        switch id {
        case "home": self = .home
        case "watching": self = .watching
        case "libraries": self = .libraries
        case "favorites": self = .favorites
        case "downloads": self = .downloads
        case "search": self = .search
        case _ where id.hasPrefix("library:"): self = .library(String(id.dropFirst(8)))
        default: return nil
        }
    }

    @MainActor var title: String {
        switch self {
        case .home: "首页"
        case .watching: "追番"
        case .libraries: "媒体库"
        case .favorites: "收藏"
        case .downloads: "下载"
        case .search: "搜索"
        case .library(let id): LibraryStore.shared.library(id: id)?.name ?? "媒体库"
        }
    }

    @MainActor var symbol: String {
        switch self {
        case .home: "house.fill"
        case .watching: "play.square.stack.fill"
        case .libraries: "square.stack.fill"
        case .favorites: "heart.fill"
        case .downloads: "arrow.down.circle.fill"
        case .search: "magnifyingglass"
        case .library(let id): LibraryStore.shared.library(id: id).map(LibraryStore.symbol) ?? "folder"
        }
    }
}

/// Pages that open over the one the bottom bar leads to.
enum Route: Hashable {
    case show(MediaItem)
    case library(Library)
    case items(String, [MediaItem])
    case resume
}

@MainActor @Observable
final class Shell {
    static let shared = Shell()

    var place = Place.home { didSet { if place != oldValue { path = [] } } }
    var path: [Route] = []
    var message: String?
    var showsSettings = false
    var addsServer = false
    var picksFile = false
    /// A file outside the app that it may read, until the next one is opened.
    @ObservationIgnored private var borrowed: URL?
    /// 0: the bottom bar, 1: opened into all pages.
    var drawer = 0.0
    /// What the bar holds between 首页 and 全部.
    private(set) var slots: [Place]

    // The recommendations on the home page.
    var showsFeed: Bool { didSet { store("home.feed", showsFeed) } }
    var feedMoves: Bool { didSet { store("home.feedMoves", feedMoves) } }
    var takesColor: Bool { didSet { store("home.takesColor", takesColor) } }

    private init() {
        let defaults = UserDefaults.standard
        let saved = (defaults.stringArray(forKey: "shell.slots") ?? []).compactMap(Place.init)
        slots = saved.count == 2 ? saved : [.watching, .libraries]
        // A launch argument arrives as text, which `bool(forKey:)` understands.
        func flag(_ key: String) -> Bool { defaults.object(forKey: key) == nil || defaults.bool(forKey: key) }
        showsFeed = flag("home.feed")
        feedMoves = flag("home.feedMoves")
        takesColor = flag("home.takesColor")
    }

    private func store(_ key: String, _ value: Bool) { UserDefaults.standard.set(value, forKey: key) }

    /// Everything the opened bar offers. The phone plays films, so libraries without any stay out.
    var others: [Place] {
        let libraries = ServerManager.shared.accounts.flatMap { LibraryStore.shared.orderedLibraries(of: $0.id) }
        return ([.watching, .libraries, .favorites, .downloads] + libraries.filter(\.holdsFilms).map { .library($0.id) }).filter { !slots.contains($0) }
    }

    func put(_ place: Place, inSlot index: Int) {
        slots[index] = place
        UserDefaults.standard.set(slots.map(\.id), forKey: "shell.slots")
        message = "\(place.title)放到底栏了"
    }

    func go(_ place: Place) {
        self.place = place
        close()
    }

    func open() { withAnimation(Self.drawerSpring) { drawer = 1 } }
    func close() { withAnimation(Self.drawerSpring) { drawer = 0 } }
    static let drawerSpring = Animation.interpolatingSpring(stiffness: 260, damping: 29)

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
        borrowed?.stopAccessingSecurityScopedResource()
        borrowed = url.startAccessingSecurityScopedResource() ? url : nil
        PlaybackLauncher.shared.playFile(url)
        PlayerModel.shared.bringForward()
    }

    /// The system knows few of them by itself.
    static let films: [UTType] = [.movie, .video] + ["mkv", "webm", "ts", "m2ts", "flv", "wmv", "avi", "rmvb", "ogm"].compactMap { UTType(filenameExtension: $0) }
}

extension Library {
    var holdsFilms: Bool { !["music", "livetv", "playlists", "books", "photos"].contains(collectionType ?? "") }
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
            MessageLabel()
        }
        .background(Theme.background.ignoresSafeArea())
        .animation(Motion.chrome, value: isCovered)
        .onChange(of: isCovered) { _, isCovered in Rotation.turn(wide: isCovered) }
        .task(id: ServerManager.shared.accounts.map(\.id)) { await LibraryStore.shared.load() }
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
            let isKept = isCovered && !Rotation.isFree && upright != .zero
            ZStack(alignment: .bottom) {
                NavigationStack(path: $shell.path) {
                    page
                        .toolbar(.hidden, for: .navigationBar)
                        .navigationDestination(for: Route.self) { route in
                            destination(route).toolbar(.hidden, for: .navigationBar).background(SwipeBack())
                        }
                }
                .environment(\.zoomSpace, zoom)
                Dock()
            }
            .frame(width: isKept ? upright.width : space.size.width, height: isKept ? upright.height : space.size.height)
            .onChange(of: space.size, initial: true) { _, size in
                if !isCovered, size.height > size.width || Rotation.isFree { upright = size }
            }
        }
        .opacity(isCovered ? 0 : 1)
        .allowsHitTesting(!isCovered)
        .accessibilityHidden(isCovered)
        .ignoresSafeArea(.keyboard)
        .sheet(isPresented: $shell.showsSettings) { SettingsPage() }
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
        case .home: HomePage()
        case .watching: WatchingPage()
        case .libraries: LibrariesPage()
        case .favorites: FavoritesPage()
        case .downloads: DownloadsPage()
        case .search: SearchPage()
        case .library(let id):
            if let library = LibraryStore.shared.library(id: id) {
                LibraryPage(library: library).id(id)
            } else if ServerManager.shared.accounts.isEmpty {
                LibrariesPage()
            } else {
                LoadingStateView()
            }
        }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .show(let item): ShowPage(item: item).zoomed(from: item.id, in: zoom)
        case .library(let library): LibraryPage(library: library, isPushed: true)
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
                    .glass(RoundedRectangle(cornerRadius: 22, style: .continuous), strength: 0.8)
                    .padding(.horizontal, 24)
                    .transition(.opacity.combined(with: .offset(y: 14)))
                    .id(message)
            }
        }
        .padding(.bottom, 96)
        .allowsHitTesting(false)
        .animation(Motion.toast, value: shell.message)
        .task(id: shell.message) {
            guard shell.message != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { shell.message = nil }
        }
    }
}
