import SwiftUI
import Observation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// What the sidebar picks.
enum SidebarItem: Hashable {
    case home
    case search
    case library(Library)
    case liveTV(serverId: String)
    case plugin(String)
    case modules
}

/// Pages pushed on the detail column's stack.
enum Route: Hashable {
    case item(MediaItem)
    /// An item opened by id (plugins' `aroha.openItem`), optionally on one season.
    case itemInSeason(MediaItem, seasonId: String?)
    case library(Library)
    case person(serverId: String, person: Person)
    case album(MediaItem)
    case artist(MediaItem)
    /// "查看全部" of a home shelf without a library (all of the section's items).
    case section(HomeSection)

    var usesFullBleedHero: Bool {
        switch self {
        case .item, .itemInSeason: true
        default: false
        }
    }
}

/// Window-wide UI state: selection, navigation stack, refresh / focus requests from menu commands.
@MainActor @Observable
final class AppState {
    static let shared = AppState()

    var selection: SidebarItem = .home {
        didSet {
            if oldValue != selection {
                path = []
                if selection != .search {
                    previousSelectionBeforeSearch = selection
                }
            }
        }
    }
    /// Non-search tab to return to when clearing or cancelling search.
    @ObservationIgnored var previousSelectionBeforeSearch: SidebarItem = .home

    var path: [Route] = []
    var pendingCatalogPluginID: String?

    /// A link selects an entry in the official directory. Only the install button can run code.
    func openCatalog(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "aroha", parts.host?.lowercased() == "modules",
              parts.user == nil, parts.password == nil, parts.port == nil,
              parts.query == nil, parts.fragment == nil else { return }
        let id = parts.path.hasPrefix("/") ? String(parts.path.dropFirst()) : parts.path
        guard id.count <= 96,
              id.isEmpty || id.range(of: #"\A[a-z][a-z0-9_-]*(?:\.[a-z0-9_-]+)+\z"#, options: .regularExpression) != nil else { return }
        path = []
        pendingStartLibrary = nil
        pendingCatalogPluginID = id
        selection = .modules
    }

    /// The main window was shown, or 「先不登录，直接进入」 was chosen on an earlier day. It then stays, server or not.
    var isInside = Settings.bool(.skipSignIn, default: false)

    func enterWithoutServer() {
        Settings.set(.skipSignIn, true)
        isInside = true
    }

    /// The page that is shown for `selection`.
    var page: SidebarItem {
        Entry.page(selection, hasServer: !ServerManager.shared.accounts.isEmpty, pages: PluginHost.shared.sidebarPages.map(\.id))
    }

    /// The last server is gone, and with it what was opened or searched for there.
    func leaveServers() {
        path = []
        searchText = ""
    }

    /// Whether the left sidebar column is shown.
    var sidebarVisible = true
    /// Bumped by ⌘R; pages reload (bypassing the cache's instant value only for the refetch).
    var refreshTick = 0
    /// Bumped by ⌘F / ⌘K; the sidebar search field takes macOS keyboard focus.
    var searchFocusTick = 0
    var searchText = ""
    /// Sheet: add a server.
    var addingServer = false

    private init() {
        let start = Settings.string(.startPage, default: "home")
        if start.hasPrefix("library:") {
            pendingStartLibrary = String(start.dropFirst("library:".count))
        }
    }

    /// Library id from the start-page setting, applied once libraries are known.
    @ObservationIgnored var pendingStartLibrary: String?

    func push(_ route: Route) { path.append(route) }

    func back() {
        if !path.isEmpty { path.removeLast() }
    }

    func toggleSidebar() {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
            sidebarVisible.toggle()
        }
    }

    func refresh() { refreshTick &+= 1 }

    /// Focuses the sidebar search box without jumping to an empty Search page. Only libraries can be searched.
    func focusSearch() {
        guard !ServerManager.shared.accounts.isEmpty else { return }
        if !sidebarVisible {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                sidebarVisible = true
            }
        }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, selection != .search {
            previousSelectionBeforeSearch = selection
            selection = .search
        }
        searchFocusTick &+= 1
    }

    /// Clears search text and returns to the previous non-search tab.
    func exitSearch() {
        searchText = ""
        if selection == .search {
            selection = previousSelectionBeforeSearch == .search ? .home : previousSelectionBeforeSearch
        }
    }

    func open(_ item: MediaItem) {
        switch item.kind {
        case .musicAlbum: push(.album(item))
        case .musicArtist: push(.artist(item))
        case .track:
            Task { await Actions.play(item) }
        case .liveChannel:
            Task { await Actions.play(item) }
        case .person:
            push(.person(serverId: item.ref.serverId, person: Person(id: item.ref.itemId, name: item.title, role: nil, type: nil, imageTag: item.images[.primary])))
        default:
            push(.item(item))
        }
    }

    func toast(_ message: String) { PluginHost.shared.toast = message }
}
