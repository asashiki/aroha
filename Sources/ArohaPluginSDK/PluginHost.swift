import SwiftUI
import Observation
import ArohaCore
import ArohaDesign
import ArohaPlayer

/// Handed to a plugin on activation. Everything registered here is torn down when the plugin is switched off.
@MainActor
public final class PluginContext {
    public let pluginId: String
    public let settings: PluginSettings
    public var player: PlayerModel { PlayerModel.shared }
    public var servers: ServerManager { ServerManager.shared }
    public unowned let host: PluginHost

    public private(set) var isInvalidated = false

    var playerObservers: [UUID] = []
    var trackProviders: [UUID] = []
    var markerProviders: [UUID] = []
    var propertyObservers: [UUID] = []
    var requestRewriters: [UUID] = []
    var controlHolds: Set<String> = []
    var tasks: [UUID: Task<Void, Never>] = [:]

    init(pluginId: String, host: PluginHost = .shared) {
        self.pluginId = pluginId
        self.host = host
        self.settings = PluginSettings(pluginId: pluginId)
    }

    // MARK: UI slots
    public func add(_ c: SidebarPage) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.sidebarPages.append(c); host.sortAll() }
    public func add(_ c: HomeShelf) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.homeShelves.append(c); host.sortAll() }
    public func add(_ c: DetailBadge) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.detailBadges.append(c); host.sortAll() }
    public func add(_ c: DetailSection) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.detailSections.append(c); host.sortAll() }
    public func add(_ c: PlayerControl) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.playerControls.append(c); host.sortAll() }
    public func add(_ c: PlayerMenuEntry) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.playerMenu.append(c); host.sortAll() }
    public func add(_ c: PlayerOverlay) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.playerOverlays.append(c) }
    public func add(_ c: ItemAction) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.itemActions.append(c) }
    public func add(_ c: Watchlist) { guard !isInvalidated else { return }; var c = c; c.pluginId = pluginId; host.watchlists.append(c) }
    public func add(_ c: SubtitlePanel) {
        guard !isInvalidated, host.subtitlePanels.count < ScriptSubtitles.maxPanels else { return }
        var c = c
        c.pluginId = pluginId
        host.subtitlePanels.append(c)
        host.subtitlePanels.sort { $0.id > $1.id }
    }
    /// Something others may call by name, see `PlayerActions`.
    public func add(_ action: PlayerAction) {
        guard !isInvalidated else { return }
        var action = action
        action.owner = pluginId
        if !PlayerActions.shared.register(action) { Log.warn("plugins", "action \(action.name) is taken, \(pluginId) can't have it") }
    }
    /// A skin to choose in the settings while the module is on.
    public func add(_ skin: Skin) {
        guard !isInvalidated else { return }
        if !ThemeState.shared.add(skin, owner: pluginId) { Log.warn("plugins", "skin \(skin.id) is taken, \(pluginId) can't have it") }
    }

    // MARK: Player hooks
    fileprivate var filtersChanged: (() -> Void)?
    public func onVideoFiltersChanged(_ handler: @escaping () -> Void) {
        guard !isInvalidated else { return }
        filtersChanged = handler
    }

    public func onPlayback(_ handler: @escaping PlayerModel.EventHandler) {
        guard !isInvalidated else { return }
        playerObservers.append(player.addObserver(handler))
    }
    public func provideTracks(_ provider: @escaping PlayerModel.TrackProvider) {
        guard !isInvalidated else { return }
        trackProviders.append(player.addTrackProvider(provider))
    }
    public func provideMarkers(_ provider: @escaping PlayerModel.MarkerProvider) {
        guard !isInvalidated else { return }
        markerProviders.append(player.addMarkerProvider(provider))
    }
    public func observeProperty(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) {
        guard !isInvalidated else { return }
        propertyObservers.append(player.observe(name, handler))
    }
    public func addRequestRewriter(_ rewriter: @escaping PlayerModel.RequestRewriter) {
        guard !isInvalidated else { return }
        requestRewriters.append(player.addRequestRewriter(rewriter))
    }
    public func holdControls(_ id: String, _ hold: Bool) {
        if hold {
            guard !isInvalidated else { return }
            controlHolds.insert(id)
            player.holdControls(id, true)
        } else {
            controlHolds.remove(id)
            player.holdControls(id, false)
        }
    }

    /// A task cancelled on deactivation; pruned automatically when it finishes.
    @discardableResult
    public func task(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        guard !isInvalidated else {
            let cancelled = Task<Void, Never> {}
            cancelled.cancel()
            return cancelled
        }
        let token = UUID()
        let t = Task { @MainActor [weak self] in
            defer { self?.tasks.removeValue(forKey: token) }
            await body()
        }
        tasks[token] = t
        return t
    }

    /// Short message on the player OSD / app toast.
    public func toast(_ message: String) {
        guard !isInvalidated else { return }
        host.toast = message
    }

    func tearDown() {
        guard !isInvalidated else { return }
        isInvalidated = true
        playerObservers.forEach(player.removeObserver)
        trackProviders.forEach(player.removeTrackProvider)
        markerProviders.forEach(player.removeMarkerProvider)
        markerProviders = []
        propertyObservers.forEach(player.unobserve)
        requestRewriters.forEach(player.removeRequestRewriter)
        for holdId in controlHolds { player.holdControls(holdId, false) }
        tasks.values.forEach { $0.cancel() }
        playerObservers = []; trackProviders = []; propertyObservers = []
        requestRewriters = []; controlHolds = []; tasks = [:]
        PlayerActions.shared.remove(owner: pluginId)
        ThemeState.shared.remove(owner: pluginId)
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
        /// Set for modules installed from the catalog.
        var receipt: CatalogReceipt?
        let make: @MainActor () -> any ArohaPlugin
        /// Config view factory (built-ins may provide one statically, without activation).
        let config: (@MainActor () -> PluginConfigView?)?
    }

    public private(set) var entries: [Entry] = []
    public private(set) var activeIds: Set<String> = []
    private(set) var takedowns: [Takedown] = []

    // Contributions (UI reads these)
    public internal(set) var sidebarPages: [SidebarPage] = []
    public internal(set) var homeShelves: [HomeShelf] = []
    public internal(set) var detailBadges: [DetailBadge] = []
    public internal(set) var detailSections: [DetailSection] = []
    public internal(set) var playerControls: [PlayerControl] = []
    public internal(set) var playerMenu: [PlayerMenuEntry] = []
    public internal(set) var playerOverlays: [PlayerOverlay] = []
    public internal(set) var itemActions: [ItemAction] = []
    public internal(set) var watchlists: [Watchlist] = []
    /// Tabs in the player's subtitle popover, the first `ScriptSubtitles.maxPanels` of them.
    public internal(set) var subtitlePanels: [SubtitlePanel] = []
    /// The danmaku module, while it is on.
    public var danmaku: (any DanmakuText)?
    public internal(set) var videoFilters: [VideoFilter] = [] {
        didSet {
            guard oldValue != videoFilters else { return }
            for context in contexts.values { context.filtersChanged?() }
        }
    }
    public var windowOverlays: [WindowOverlay] = []
    /// Asked in turn about every `aroha://` link; the first that answers true has taken it.
    @ObservationIgnored public var urlHandlers: [@MainActor (URL) -> Bool] = []
    /// Placeholder cards for modules not built yet ("发现" page).
    public var planned: [PluginManifest] = []

    /// Bumped on every plugin settings write so views reading `PluginSettings` redraw.
    public var settingsVersion: Int {
        get { ModuleSettings.shared.version }
        set { ModuleSettings.shared.version = newValue }
    }
    public var toast: String?

    @ObservationIgnored private var instances: [String: any ArohaPlugin] = [:]
    @ObservationIgnored private var contexts: [String: PluginContext] = [:]
    @ObservationIgnored private var lifecycleQueue: [String: (token: UUID, task: Task<Void, Never>)] = [:]
    @ObservationIgnored private var lifecycleGeneration: [String: UInt64] = [:]

    /// Holds the id of the script that is starting right now.
    @ObservationIgnored private let startMarker: URL

    /// For script plugins: `resolver` and `protocols` replace the network in a check, `openURL` the browser.
    @ObservationIgnored private let resolver: HostResolver
    @ObservationIgnored private let protocols: [AnyClass]
    @ObservationIgnored let openURL: @MainActor (URL) -> Void

    #if os(macOS)
    /// The program that modules with a `service` share. Made when the first of them starts.
    @ObservationIgnored public private(set) lazy var service = makeService()
    @ObservationIgnored private let makeService: @MainActor () -> AniRssService
    @ObservationIgnored private var serviceUsers: Set<String> = []
    /// Sites besides `hosts` that the service may be sent to. Only a check has any, for a feed on this Mac.
    @ObservationIgnored let feeds: Set<Origin>
    #endif
    @ObservationIgnored private let allowsLocalServices: Bool
    /// The AI service from the settings, another one in a check.
    @ObservationIgnored let ai: AIService
    /// Where `aroha.cache` keeps its folders.
    @ObservationIgnored let caches: URL

    /// For developing a module with a `service` from a local folder. A release does so only when it was started with this
    /// argument. Read from the process itself: `UserDefaults` sees arguments too, but scripts and settings can write there.
    nonisolated static let isDevelopment: Bool = {
        #if DEBUG
        return true
        #else
        return CommandLine.arguments.contains("--allow-local-services")
        #endif
    }()

    #if os(macOS)
    init(startMarker: URL = ArohaPaths.plugins.appendingPathComponent("starting"), resolver: HostResolver = .system,
         protocols: [AnyClass] = [], openURL: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) },
         service: @escaping @MainActor () -> AniRssService = { .shared }, feeds: Set<Origin> = [],
         allowsLocalServices: Bool = PluginHost.isDevelopment, ai: AIService = .shared,
         caches: URL = ArohaPaths.caches.appendingPathComponent("Modules", isDirectory: true)) {
        self.startMarker = startMarker; self.resolver = resolver; self.protocols = protocols; self.openURL = openURL
        makeService = service; self.feeds = feeds; self.allowsLocalServices = allowsLocalServices; self.ai = ai; self.caches = caches
    }
    #else
    private init() {
        startMarker = ArohaPaths.plugins.appendingPathComponent("starting")
        resolver = .system
        protocols = []
        openURL = { UIApplication.shared.open($0) }
        allowsLocalServices = Self.isDevelopment
        ai = .shared
        caches = ArohaPaths.caches.appendingPathComponent("Modules", isDirectory: true)
    }
    #endif

    /// The one place that decides whether a module gets the `service` it names: only the official one, as it came from the
    /// catalog. An id proves nothing, any folder can claim it. `receipt` nil: a folder of the user's.
    func allowsService(_ manifest: PluginManifest, _ receipt: CatalogReceipt?) -> Bool {
        guard let service = manifest.service, let owner = ScriptPlugins.services[service] else { return false }
        guard let receipt else { return allowsLocalServices }
        return receipt.catalogSource == nil && manifest.id == owner
    }

    /// Likewise for `ai`, which costs the user money: any official module that names it.
    func allowsAI(_ manifest: PluginManifest, _ receipt: CatalogReceipt?) -> Bool {
        guard manifest.ai?.isEmpty == false else { return false }
        return receipt.map { $0.catalogSource == nil } ?? allowsLocalServices
    }

    /// Does this installed module get its `service`?
    public func usesService(_ id: String) -> Bool {
        entries.first { $0.id == id }.map { allowsService($0.manifest, $0.receipt) } ?? false
    }

    #if os(macOS)
    /// Called by the modules that get it. It runs while any of them is on.
    func useService(_ id: String, _ on: Bool) {
        let wasUsed = !serviceUsers.isEmpty
        if on { serviceUsers.insert(id) } else { serviceUsers.remove(id) }
        guard wasUsed == serviceUsers.isEmpty else { return }
        if on { service.attach() } else { service.detach() }
    }
    #endif

    // MARK: Registration
    public func register<P: BuiltinPlugin>(_ type: P.Type, config: (@MainActor () -> PluginConfigView?)? = nil) {
        entries.removeAll { $0.id == P.manifest.id }
        entries.append(Entry(manifest: P.manifest, folder: nil, make: { P() }, config: config))
    }

    /// A script plugin: a folder the user installed (no receipt) or a catalog package.
    func registerScript(_ manifest: PluginManifest, at folder: URL, receipt: CatalogReceipt?) {
        let entry = Entry(manifest: manifest, folder: folder, receipt: receipt, make: { [resolver, protocols, unowned self] in
            ScriptPlugin(manifest: manifest, folder: folder, resolver: resolver, protocols: protocols,
                         usesService: allowsService(manifest, receipt), usesAI: allowsAI(manifest, receipt))
        }, config: nil)
        // An update stays where the module was in the list.
        if let index = entries.firstIndex(where: { $0.id == manifest.id }) { entries[index] = entry } else { entries.append(entry) }
    }

    public func manifest(_ id: String) -> PluginManifest? { entries.first { $0.id == id }?.manifest }
    public func configView(_ id: String) -> PluginConfigView? { entries.first { $0.id == id }?.config?() }
    /// The repository an installed unofficial module came from.
    public func source(_ id: String) -> CatalogSource? { entries.first { $0.id == id }?.receipt?.catalogSource }

    // MARK: Takedowns
    /// Set when the installed version was taken down. Folders the user installed by hand are theirs to judge.
    public func takedown(_ id: String) -> Takedown? {
        guard !takedowns.isEmpty, let entry = entries.first(where: { $0.id == id }), entry.receipt != nil else { return nil }
        return takedowns.first { $0.covers(entry.manifest) }
    }

    /// Stops what the new list names and brings back what it no longer names.
    func apply(_ list: [Takedown]) {
        guard list != takedowns else { return }
        let before = Set(entries.map(\.id).filter { takedown($0) != nil })
        takedowns = list
        for entry in entries {
            if takedown(entry.id) != nil {
                guard activeIds.contains(entry.id) else { continue }
                deactivate(entry.id)
                toast = "「\(entry.manifest.name)」已下架，已停用"
            } else if before.contains(entry.id), isEnabled(entry.id) {
                enqueueLifecycle(entry.id) { await self.performActivate(entry.id) }
            }
        }
    }

    // MARK: On / off
    private func enabledKey(_ id: String) -> String { ModuleDefaults.enabledKey(id) }

    /// The user's own switch. A takedown leaves it alone, so the module comes back as it was.
    func isSwitchedOn(_ id: String) -> Bool {
        _ = settingsVersion
        let defaults = UserDefaults.standard, key = enabledKey(id)
        // A launch argument (`-plugin.<id>.enabled YES`) arrives as text, which `bool(forKey:)` understands.
        if defaults.object(forKey: key) != nil { return defaults.bool(forKey: key) }
        return manifest(id)?.enabledByDefault ?? false
    }

    public func isEnabled(_ id: String) -> Bool { isSwitchedOn(id) && takedown(id) == nil }

    public func isActive(_ id: String) -> Bool { activeIds.contains(id) }

    public func setEnabled(_ id: String, _ on: Bool) {
        guard !on || takedown(id) == nil else { return }
        UserDefaults.standard.set(on, forKey: enabledKey(id))
        settingsVersion &+= 1
        enqueueLifecycle(id) {
            if on {
                await self.performActivate(id)
            } else {
                self.performDeactivate(id)
            }
        }
    }

    /// Activates every enabled plugin (app launch).
    public func activateEnabled() async {
        for e in entries where isEnabled(e.id) { await activate(e.id) }
    }

    public func activate(_ id: String) async {
        let task = enqueueLifecycle(id) { await self.performActivate(id) }
        await task.value
    }

    public func deactivate(_ id: String) {
        lifecycleGeneration[id, default: 0] &+= 1
        performDeactivate(id)
    }

    @discardableResult
    private func enqueueLifecycle(_ id: String, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = lifecycleQueue[id]?.task
        let token = UUID()
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self else { return }
            await work()
            if self.lifecycleQueue[id]?.token == token {
                self.lifecycleQueue.removeValue(forKey: id)
            }
        }
        lifecycleQueue[id] = (token, task)
        return task
    }

    /// A script that crashes the app or never returns would do it again at every launch, before anyone can reach its
    /// switch. Its id then stays on disk for `stopFailedStart`. Starting is synchronous, so there is only ever one.
    private func start(_ script: ScriptPlugin, _ context: PluginContext) {
        try? Data(script.manifest.id.utf8).write(to: startMarker)
        script.activate(context)
        try? FileManager.default.removeItem(at: startMarker)
    }

    /// Switches off the script the app last went down with. Call before anything is activated.
    func stopFailedStart() {
        guard let id = try? String(contentsOf: startMarker, encoding: .utf8) else { return }
        if let manifest = manifest(id) {
            setEnabled(id, false)
            toast = "「\(manifest.name)」上次启动时出错，已停用"
        }
        try? FileManager.default.removeItem(at: startMarker)
    }

    private func performActivate(_ id: String) async {
        guard instances[id] == nil, takedown(id) == nil, let entry = entries.first(where: { $0.id == id }) else { return }
        let gen = lifecycleGeneration[id, default: 0] &+ 1
        lifecycleGeneration[id] = gen
        let plugin = entry.make()
        let ctx = PluginContext(pluginId: id, host: self)
        instances[id] = plugin
        contexts[id] = ctx
        activeIds.insert(id)
        if let script = plugin as? ScriptPlugin { start(script, ctx) } else { await plugin.activate(ctx) }
        if lifecycleGeneration[id] != gen || ctx.isInvalidated {
            ctx.tearDown()
            if let current = instances[id], (current as AnyObject) === (plugin as AnyObject) {
                instances.removeValue(forKey: id)
                contexts.removeValue(forKey: id)
                activeIds.remove(id)
            }
            return
        }
        Log.info("plugins", "activated \(id)")
    }

    private func performDeactivate(_ id: String) {
        let plugin = instances.removeValue(forKey: id)
        let ctx = contexts.removeValue(forKey: id)
        guard plugin != nil || ctx != nil else { return }
        ctx?.tearDown()
        plugin?.deactivate()
        activeIds.remove(id)
        Log.info("plugins", "deactivated \(id)")
    }

    /// The live instance of a plugin (for its own views to reach it). nil when off.
    public func instance<P: ArohaPlugin>(_ type: P.Type, id: String) -> P? { instances[id] as? P }

    /// Is one of its module pages on screen, or its script still waiting for answers?
    func isBusy(_ id: String) -> Bool {
        guard let script = instances[id] as? ScriptPlugin else { return false }
        return script.hasRecentRequests || script.pages.contains(where: \.isOpen) || script.panel?.isOpen == true
    }

    /// Removes a script plugin from disk (built-ins can only be switched off).
    @discardableResult public func uninstall(_ id: String) -> Bool {
        guard canUninstall(id), let folder = entries.first(where: { $0.id == id })?.folder else { return false }
        do { try FileManager.default.removeItem(at: folder) }
        catch { return false }
        #if os(macOS)
        let usedService = usesService(id)
        #endif
        deactivate(id)
        let cache = ScriptCache.folder(of: id, in: caches)
        ScriptCache.queue.async { try? FileManager.default.removeItem(at: cache) }
        entries.removeAll { $0.id == id && $0.manifest.kind == .script }
        #if os(macOS)
        // The program goes with the last module that gets it. One that only claims to need it doesn't count.
        if usedService, !entries.contains(where: { usesService($0.id) }) { Task { await service.uninstall() } }
        #endif
        return true
    }

    /// Commit a validated catalog package without yielding between teardown, startup and registration.
    /// The caller rolls back the directory before reactivating the previous factory on failure.
    func installScript(_ manifest: PluginManifest, at folder: URL, receipt: CatalogReceipt?, enabled: Bool) throws {
        let id = manifest.id
        let old = entries.first { $0.id == id }
        deactivate(id)
        registerScript(manifest, at: folder, receipt: receipt)
        if enabled {
            let plugin = ScriptPlugin(manifest: manifest, folder: folder, resolver: resolver, protocols: protocols,
                                      usesService: allowsService(manifest, receipt), usesAI: allowsAI(manifest, receipt))
            let context = PluginContext(pluginId: id, host: self)
            start(plugin, context)
            guard plugin.jsContext != nil, plugin.lastError == nil else {
                context.tearDown()
                plugin.deactivate()
                if let index = entries.firstIndex(where: { $0.id == id }) {
                    if let old { entries[index] = old } else { entries.remove(at: index) }
                }
                throw CatalogError.activation
            }
            instances[id] = plugin
            contexts[id] = context
            activeIds.insert(id)
        }
        UserDefaults.standard.set(enabled, forKey: enabledKey(id))
        settingsVersion &+= 1
    }

    public func canUninstall(_ id: String) -> Bool {
        entries.contains { $0.id == id && $0.manifest.kind == .script && $0.folder != nil }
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
        watchlists.removeAll { $0.pluginId == id }
        subtitlePanels.removeAll { $0.pluginId == id }
        videoFilters.removeAll { $0.pluginId == id }
    }

    func sortAll() {
        // Pages of modules share one order. By id they stay where they are when a module is updated.
        sidebarPages.sort { ($0.order, $0.id) < ($1.order, $1.id) }
        homeShelves.sort { $0.order < $1.order }
        detailBadges.sort { $0.order < $1.order }
        detailSections.sort { $0.order < $1.order }
        playerControls.sort { $0.order < $1.order }
        playerMenu.sort { $0.order < $1.order }
    }

    /// Menu items for a placement, built now.
    public func menuItems(_ placement: MenuPlacement, player: PlayerModel) -> [PluginMenuItem] {
        playerMenu.filter { $0.placement.contains(placement) }.compactMap { $0.make(player) }
    }

    public var fixedControls: [PlayerControl] { playerControls.filter(\.isFixed) }

    /// Menu items for the player's `···` More popover, without the modules that are always on the control bar.
    public func overflowMoreMenuItems(player: PlayerModel) -> [PluginMenuItem] {
        let fixed = Set(fixedControls.map(\.pluginId))
        return playerMenu
            .filter { $0.placement.contains(.moreMenu) && !fixed.contains($0.pluginId) }
            .compactMap { $0.make(player) }
    }
}
