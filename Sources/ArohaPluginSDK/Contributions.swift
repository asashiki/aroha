import SwiftUI
import ArohaCore
import ArohaPlayer

// The extension points ("slots") the app opens to plugins. Each contribution carries the id of the plugin that made it
// (filled in by `PluginContext`), an `order` (lower first) and a view builder. The host keeps them in arrays the UI
// reads; the UI decides placement and limits (e.g. at most `PlayerControlLimit` control-bar buttons).

/// Max plugin buttons on the player's control bar; extra ones fall into the "…" menu as menu items.
public let PlayerControlLimit = 3

public struct SidebarPage: Identifiable {
    public var id: String
    public var pluginId = ""
    public var title: String
    public var symbol: String
    public var order: Int
    public var content: @MainActor () -> AnyView
    public init<V: View>(id: String, title: String, symbol: String, order: Int = 100, @ViewBuilder content: @escaping @MainActor () -> V) {
        self.id = id; self.title = title; self.symbol = symbol; self.order = order
        self.content = { AnyView(content()) }
    }
}

/// An item in one of the signed-in libraries.
public struct LibraryLocation: Hashable, Sendable {
    /// Asks the main window to show an item. userInfo: `serverId`, `itemId`, optional `seasonId`.
    public static let openRequest = Notification.Name("aroha.openItem")

    public var serverId: String
    public var itemId: String
    public var seasonId: String?
    public init(serverId: String, itemId: String, seasonId: String? = nil) {
        self.serverId = serverId; self.itemId = itemId; self.seasonId = seasonId
    }

    @MainActor public func open() {
        var info = ["serverId": serverId, "itemId": itemId]
        info["seasonId"] = seasonId
        NotificationCenter.default.post(name: Self.openRequest, object: nil, userInfo: info)
    }
}

/// A show by its Bangumi subject.
public struct FollowedWork: Hashable, Sendable {
    public var subject: Int
    public var title: String
    public init(subject: Int, title: String) { self.subject = subject; self.title = title }
}

/// Shows followed on a tracking site, from the module that is signed in there. Scripts get them from
/// `aroha.library.following()`.
public struct Watchlist: Identifiable {
    public var id: String
    public var pluginId = ""
    /// Reads observable state: an open page is refreshed when the list changes.
    public var works: @MainActor () -> [FollowedWork]
    /// Number of main episodes of a subject, nil when unknown.
    public var episodes: @MainActor (Int) async -> Int?
    /// Where the libraries have a subject. Has to stop when it is cancelled.
    public var locate: @MainActor (Int) async -> LibraryLocation?
    /// Brings what the site says about the episodes of these subjects into `WorkStore`.
    public var noteWatched: @MainActor ([Int]) async -> Void
    /// Links the seasons on media servers that are these subjects beyond doubt, so that both count as one work.
    public var linkCopies: @MainActor ([Int]) async -> Void
    public init(id: String, works: @escaping @MainActor () -> [FollowedWork],
                episodes: @escaping @MainActor (Int) async -> Int? = { _ in nil },
                locate: @escaping @MainActor (Int) async -> LibraryLocation? = { _ in nil },
                noteWatched: @escaping @MainActor ([Int]) async -> Void = { _ in },
                linkCopies: @escaping @MainActor ([Int]) async -> Void = { _ in }) {
        self.id = id; self.works = works; self.episodes = episodes; self.locate = locate; self.noteWatched = noteWatched
        self.linkCopies = linkCopies
    }
}

public struct HomeShelf: Identifiable {
    public var id: String
    public var pluginId = ""
    public var order: Int
    /// Return nil to show nothing (e.g. not signed in).
    public var content: @MainActor () -> AnyView?
    public init(id: String, order: Int = 100, content: @escaping @MainActor () -> AnyView?) {
        self.id = id; self.order = order; self.content = content
    }
}

/// Season selected by the host's tabs. Badges still receive the original series, including
/// its title and provider IDs, without asking the user to pick a season a second time.
private struct DetailSeasonKey: EnvironmentKey {
    static let defaultValue: MediaItem? = nil
}

public extension EnvironmentValues {
    var detailSeason: MediaItem? {
        get { self[DetailSeasonKey.self] }
        set { self[DetailSeasonKey.self] = newValue }
    }
}

/// Resolve a library's series-wide Next Up hint against the episodes actually on screen.
/// A tracker's watched count is not an episode number or a playback position.
public enum EpisodeContinuation {
    public static func canResume(_ item: MediaItem) -> Bool {
        !item.user.played && item.user.position > 0 && (item.progress ?? 0) < 0.95
    }

    public static func next(in episodes: [MediaItem], suggested: MediaItem?) -> MediaItem? {
        if let resume = episodes.filter(canResume).max(by: {
            ($0.user.lastPlayed ?? .distantPast) < ($1.user.lastPlayed ?? .distantPast)
        }) {
            return resume
        }
        if let suggested, let local = episodes.first(where: { $0.ref == suggested.ref }), !local.user.played {
            return local
        }
        return episodes.first { !$0.user.played }
    }
}

/// Small chip next to the rating line on the detail page.
public struct DetailBadge: Identifiable {
    public var id: String
    public var pluginId = ""
    public var order: Int
    public var content: @MainActor (MediaItem) -> AnyView?
    public init(id: String, order: Int = 100, content: @escaping @MainActor (MediaItem) -> AnyView?) {
        self.id = id; self.order = order; self.content = content
    }
}

/// A block on the detail page under the overview.
public struct DetailSection: Identifiable {
    public var id: String
    public var pluginId = ""
    public var order: Int
    public var content: @MainActor (MediaItem) -> AnyView?
    public init(id: String, order: Int = 100, content: @escaping @MainActor (MediaItem) -> AnyView?) {
        self.id = id; self.order = order; self.content = content
    }
}

/// A button on the player's control bar (it may open its own popover). Over the limit → shown as `fallbackMenu`.
public struct PlayerControl: Identifiable {
    public var id: String
    public var pluginId = ""
    public var order: Int
    public var content: @MainActor (PlayerModel) -> AnyView
    public var fallbackMenu: PluginMenuItem?
    public init<V: View>(id: String, order: Int = 100, fallbackMenu: PluginMenuItem? = nil, @ViewBuilder content: @escaping @MainActor (PlayerModel) -> V) {
        self.id = id; self.order = order; self.fallbackMenu = fallbackMenu
        self.content = { AnyView(content($0)) }
    }
}

/// Where a menu item shows in the player.
public struct MenuPlacement: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    /// The "…" menu at the bottom right of the control bar.
    public static let moreMenu = MenuPlacement(rawValue: 1)
    /// Right-click on the video.
    public static let contextMenu = MenuPlacement(rawValue: 2)
    public static let both: MenuPlacement = [.moreMenu, .contextMenu]
}

/// Declarative menu entry, rendered both as SwiftUI `Menu` content and as a context menu.
public struct PluginMenuItem: Identifiable {
    public enum Kind {
        case action(@MainActor () -> Void)
        case toggle(isOn: @MainActor () -> Bool, set: @MainActor (Bool) -> Void)
        /// Pick one of `options` (value, label).
        case picker(options: [(String, String)], selected: @MainActor () -> String?, select: @MainActor (String) -> Void)
        case submenu([PluginMenuItem])
        case divider
    }
    public var id: String
    public var title: String
    public var symbol: String?
    public var kind: Kind
    public var shortcut: KeyEquivalent?
    public var modifiers: EventModifiers
    public var disabled: Bool
    public init(id: String, title: String, symbol: String? = nil, shortcut: KeyEquivalent? = nil, modifiers: EventModifiers = [], disabled: Bool = false, kind: Kind) {
        self.id = id; self.title = title; self.symbol = symbol; self.kind = kind; self.shortcut = shortcut; self.modifiers = modifiers; self.disabled = disabled
    }
    public static func divider(_ id: String) -> PluginMenuItem { .init(id: id, title: "", kind: .divider) }
}

public struct PlayerMenuEntry: Identifiable {
    public var id: String
    public var pluginId = ""
    public var placement: MenuPlacement
    public var order: Int
    /// Built each time the menu opens, so titles/state are current. Return nil to hide (e.g. not applicable).
    public var make: @MainActor (PlayerModel) -> PluginMenuItem?
    public init(id: String, placement: MenuPlacement = .both, order: Int = 100, make: @escaping @MainActor (PlayerModel) -> PluginMenuItem?) {
        self.id = id; self.placement = placement; self.order = order; self.make = make
    }
}

/// A layer drawn over the video (danmaku, HUD, chat bubbles). Must not take focus or block clicks unless `interactive`.
public struct PlayerOverlay: Identifiable {
    public enum Layer: Int, Comparable, Sendable {
        /// Under subtitles' visual band (e.g. danmaku).
        case belowControls = 0
        /// HUDs and cards.
        case hud = 1
        /// Above the controls (rare: toasts).
        case top = 2
        public static func < (a: Layer, b: Layer) -> Bool { a.rawValue < b.rawValue }
    }
    public var id: String
    public var pluginId = ""
    public var layer: Layer
    public var interactive: Bool
    public var content: @MainActor (PlayerModel) -> AnyView
    public init<V: View>(id: String, layer: Layer = .belowControls, interactive: Bool = false, @ViewBuilder content: @escaping @MainActor (PlayerModel) -> V) {
        self.id = id; self.layer = layer; self.interactive = interactive
        self.content = { AnyView(content($0)) }
    }
}

/// Something drawn over the main window, player or not, whether its module is on or off. Must be empty when it has nothing to show.
public struct WindowOverlay: Identifiable {
    public var id: String
    public var content: @MainActor () -> AnyView
    public init<V: View>(id: String, @ViewBuilder content: @escaping @MainActor () -> V) {
        self.id = id
        self.content = { AnyView(content()) }
    }
}

/// Context-menu actions on a poster / item anywhere in the library.
public struct ItemAction: Identifiable {
    public var id: String
    public var pluginId = ""
    public var make: @MainActor (MediaItem) -> PluginMenuItem?
    public init(id: String, make: @escaping @MainActor (MediaItem) -> PluginMenuItem?) { self.id = id; self.make = make }
}
