import SwiftUI
import Observation
import ArohaCore
import ArohaPlayer

/// Handed to a plugin on activation. Everything registered here is torn down when the plugin is switched off.
@MainActor
public final class PluginContext {
    public let pluginId: String
    public let settings: PluginSettings
    public var player: PlayerModel { PlayerModel.shared }
    public var servers: ServerManager { ServerManager.shared }
    public var host: PluginHost { PluginHost.shared }

    var playerObservers: [UUID] = []
    var trackProviders: [UUID] = []
    var propertyObservers: [UUID] = []
    var tasks: [Task<Void, Never>] = []

    init(pluginId: String) {
        self.pluginId = pluginId
        self.settings = PluginSettings(pluginId: pluginId)
    }

    // MARK: UI slots
    public func add(_ c: SidebarPage) { var c = c; c.pluginId = pluginId; host.sidebarPages.append(c); host.sortAll() }
    public func add(_ c: HomeShelf) { var c = c; c.pluginId = pluginId; host.homeShelves.append(c); host.sortAll() }
    public func add(_ c: DetailBadge) { var c = c; c.pluginId = pluginId; host.detailBadges.append(c); host.sortAll() }
    public func add(_ c: DetailSection) { var c = c; c.pluginId = pluginId; host.detailSections.append(c); host.sortAll() }
    public func add(_ c: PlayerControl) { var c = c; c.pluginId = pluginId; host.playerControls.append(c); host.sortAll() }
    public func add(_ c: PlayerMenuEntry) { var c = c; c.pluginId = pluginId; host.playerMenu.append(c); host.sortAll() }
    public func add(_ c: PlayerOverlay) { var c = c; c.pluginId = pluginId; host.playerOverlays.append(c) }
    public func add(_ c: ItemAction) { var c = c; c.pluginId = pluginId; host.itemActions.append(c) }

    // MARK: Player hooks
    public func onPlayback(_ handler: @escaping PlayerModel.EventHandler) {
        playerObservers.append(player.addObserver(handler))
    }
    public func provideTracks(_ provider: @escaping PlayerModel.TrackProvider) {
        trackProviders.append(player.addTrackProvider(provider))
    }
    public func observeProperty(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) {
        propertyObservers.append(player.observe(name, handler))
    }

    /// A task cancelled on deactivation.
    @discardableResult
    public func task(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let t = Task { @MainActor in await body() }
        tasks.append(t)
        return t
    }

    /// Short message on the player OSD / app toast.
    public func toast(_ message: String) { host.toast = message }

    func tearDown() {
        playerObservers.forEach(player.removeObserver)
        trackProviders.forEach(player.removeTrackProvider)
        propertyObservers.forEach(player.unobserve)
        tasks.forEach { $0.cancel() }
        playerObservers = []; trackProviders = []; propertyObservers = []; tasks = []
        host.removeContributions(of: pluginId)
    }
}

/// A plugin's custom config view (shown when its card is opened in the Modules centre). Without one, the manifest's
/// `config` fields are rendered as a form.
public struct PluginConfigView {
    public var content: @MainActor () -> AnyView
    public init<V: View>(@ViewBuilder _ content: @escaping @MainActor () -> V) { self.content = { AnyView(content()) } }
}

/// Owns plugin registrations, on/off state, live instances and the contributions the UI renders.
@MainActor @Observable
public final class PluginHost {
    public static let shared = PluginHost()

    public struct Entry: Identifiable {
        public var manifest: PluginManifest
        public var id: String { manifest.id }
        /// Script plugins: their folder.
        public var folder: URL?
        let make: @MainActor () -> any ArohaPlugin
        /// Config view factory (built-ins may provide one statically, without activation).
        let config: (@MainActor () -> PluginConfigView?)?
    }

    public private(set) var entries: [Entry] = []
    public private(set) var activeIds: Set<String> = []

    // Contributions (UI reads these)
    public internal(set) var sidebarPages: [SidebarPage] = []
    public internal(set) var homeShelves: [HomeShelf] = []
    public internal(set) var detailBadges: [DetailBadge] = []
    public internal(set) var detailSections: [DetailSection] = []
    public internal(set) var playerControls: [PlayerControl] = []
    public internal(set) var playerMenu: [PlayerMenuEntry] = []
    public internal(set) var playerOverlays: [PlayerOverlay] = []
    public internal(set) var itemActions: [ItemAction] = []
    /// Placeholder cards for modules not built yet ("发现" page).
    public var planned: [PluginManifest] = []

    /// Bumped on every plugin settings write so views reading `PluginSettings` redraw.
    public var settingsVersion = 0
    public var toast: String?

    @ObservationIgnored private var instances: [String: any ArohaPlugin] = [:]
    @ObservationIgnored private var contexts: [String: PluginContext] = [:]

    public init() {}

    // MARK: Registration
    public func register<P: BuiltinPlugin>(_ type: P.Type, config: (@MainActor () -> PluginConfigView?)? = nil) {
        entries.removeAll { $0.id == P.manifest.id }
        entries.append(Entry(manifest: P.manifest, folder: nil, make: { P() }, config: config))
    }

    /// Registers an already-built plugin factory (script plugins).
    public func register(manifest: PluginManifest, folder: URL?, make: @escaping @MainActor () -> any ArohaPlugin,
                         config: (@MainActor () -> PluginConfigView?)? = nil) {
        entries.removeAll { $0.id == manifest.id }
        entries.append(Entry(manifest: manifest, folder: folder, make: make, config: config))
    }

    public func manifest(_ id: String) -> PluginManifest? { entries.first { $0.id == id }?.manifest }
    public func configView(_ id: String) -> PluginConfigView? { entries.first { $0.id == id }?.config?() }

    // MARK: On / off
    private func enabledKey(_ id: String) -> String { "plugin.\(id).enabled" }

    public func isEnabled(_ id: String) -> Bool {
        _ = settingsVersion
        if let v = UserDefaults.standard.object(forKey: enabledKey(id)) as? Bool { return v }
        return manifest(id)?.enabledByDefault ?? false
    }

    public func isActive(_ id: String) -> Bool { activeIds.contains(id) }

    public func setEnabled(_ id: String, _ on: Bool) {
        UserDefaults.standard.set(on, forKey: enabledKey(id))
        settingsVersion &+= 1
        Task { on ? await activate(id) : deactivate(id) }
    }

    /// Activates every enabled plugin (app launch).
    public func activateEnabled() async {
        for e in entries where isEnabled(e.id) { await activate(e.id) }
    }

    public func activate(_ id: String) async {
        guard instances[id] == nil, let entry = entries.first(where: { $0.id == id }) else { return }
        let plugin = entry.make()
        let ctx = PluginContext(pluginId: id)
        instances[id] = plugin
        contexts[id] = ctx
        activeIds.insert(id)
        await plugin.activate(ctx)
        Log.info("plugins", "activated \(id)")
    }

    public func deactivate(_ id: String) {
        guard let plugin = instances.removeValue(forKey: id) else { return }
        plugin.deactivate()
        contexts.removeValue(forKey: id)?.tearDown()
        activeIds.remove(id)
        Log.info("plugins", "deactivated \(id)")
    }

    /// The live instance of a plugin (for its own views to reach it). nil when off.
    public func instance<P: ArohaPlugin>(_ type: P.Type, id: String) -> P? { instances[id] as? P }

    /// Removes a script plugin from disk (built-ins can only be switched off).
    public func uninstall(_ id: String) {
        deactivate(id)
        if let folder = entries.first(where: { $0.id == id })?.folder { try? FileManager.default.removeItem(at: folder) }
        entries.removeAll { $0.id == id && $0.manifest.kind == .script }
    }

    // MARK: Contributions
    func removeContributions(of id: String) {
        sidebarPages.removeAll { $0.pluginId == id }
        homeShelves.removeAll { $0.pluginId == id }
        detailBadges.removeAll { $0.pluginId == id }
        detailSections.removeAll { $0.pluginId == id }
        playerControls.removeAll { $0.pluginId == id }
        playerMenu.removeAll { $0.pluginId == id }
        playerOverlays.removeAll { $0.pluginId == id }
        itemActions.removeAll { $0.pluginId == id }
    }

    func sortAll() {
        sidebarPages.sort { $0.order < $1.order }
        homeShelves.sort { $0.order < $1.order }
        detailBadges.sort { $0.order < $1.order }
        detailSections.sort { $0.order < $1.order }
        playerControls.sort { $0.order < $1.order }
        playerMenu.sort { $0.order < $1.order }
    }

    /// Menu items for a placement, built now.
    public func menuItems(_ placement: MenuPlacement, player: PlayerModel) -> [PluginMenuItem] {
        var items = playerMenu.filter { $0.placement.contains(placement) }.compactMap { $0.make(player) }
        if placement.contains(.moreMenu) {
            items += playerControls.dropFirst(PlayerControlLimit).compactMap(\.fallbackMenu)
        }
        return items
    }

    public var visibleControls: [PlayerControl] { Array(playerControls.prefix(PlayerControlLimit)) }
}
