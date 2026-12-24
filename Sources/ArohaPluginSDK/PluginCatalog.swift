import Foundation
import Observation
import ArohaCore

public enum CatalogStatus: Equatable, Sendable {
    case available, installed, update, conflict, unsupported
}

/// The GitHub repository an unofficial module was collected from.
public struct CatalogSource: Codable, Hashable, Sendable {
    /// `owner/name`, for display. `repoId` is what survives a rename and cannot be taken over.
    public let repo: String
    public let repoId: Int
    public let commit: String
    public let stars: Int
    public let license: String
}

public struct CatalogPlugin: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { manifest.id }
    public let manifest: PluginManifest
    public let path: String
    public let sha256: String
    /// nil for official modules.
    public let source: CatalogSource?

    var receipt: CatalogReceipt { CatalogReceipt(catalogSHA256: sha256, catalogSource: source) }

    /// Same files from the same place. Stars change between two refreshes.
    func isSame(_ other: CatalogPlugin) -> Bool {
        manifest == other.manifest && path == other.path && sha256 == other.sha256
            && source?.repoId == other.source?.repoId
    }
}

/// Where an installed catalog module came from, kept inside its manifest.json.
struct CatalogReceipt: Codable, Hashable, Sendable {
    let catalogSHA256: String
    let catalogSource: CatalogSource?
}

/// What the user has to agree to before `plugin` is installed.
public struct InstallConsent: Identifiable, Hashable, Sendable {
    public let plugin: CatalogPlugin
    public let isUpdate: Bool
    /// Everything it can reach, read and run; for an update only what is new.
    public let hosts: [String]
    public let access: [String]
    public var service: String?
    public var id: String { plugin.id }
}

enum CatalogError: String, Error, LocalizedError {
    case invalid = "模块目录格式不正确，请稍后重试"
    case source = "无法从 Aroha 官网获取模块，请稍后重试"
    case missing = "官网上没有这个文件，请刷新后重试"
    case limit = "模块文件过大"
    case consent = "请先确认模块的权限"
    case conflict = "模块已更改或与本地模块冲突，请刷新后重试"
    case checksum = "下载的模块与目录不符，请刷新后重试"
    case script = "模块脚本无效，无法安装"
    case activation = "模块未能启动，安装已取消"
    case disk = "无法保存模块，请检查磁盘空间和文件权限"
    var errorDescription: String? { rawValue }
}

@MainActor @Observable
public final class PluginCatalog {
    public static let shared = PluginCatalog()
    /// Official modules this app can offer.
    public private(set) var plugins: [CatalogPlugin] = []
    /// Unofficial ones, in the order of the feed.
    public private(set) var community: [CatalogPlugin] = []
    public private(set) var isLoading = false
    public private(set) var error: String?
    public private(set) var communityError: String?
    public private(set) var installing: Set<String> = []

    private let host: PluginHost
    private let root: URL
    private let app: AppInfo
    private let download: @Sendable (URL, Int) async throws -> Data
    private var takedownFile: TakedownFile { TakedownFile(root: root, download: download) }
    // The feeds as received. The public lists leave out what is taken down or made for other platforms.
    @ObservationIgnored private var officialFeed: [CatalogPlugin] = []
    @ObservationIgnored private var communityFeed: [CatalogPlugin] = []
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var takedownWatch: Task<Void, Never>?

    // No public initializer: both the feed and every download are first-party only.
    init(host: PluginHost = .shared, root: URL = ScriptPlugins.catalogRoot, app: AppInfo = .current,
         download: @escaping @Sendable (URL, Int) async throws -> Data = CatalogFiles.download) {
        self.host = host
        self.root = root
        self.app = app
        self.download = download
    }

    public func refresh() async {
        if let refreshTask { await refreshTask.value; return }
        isLoading = true
        error = nil
        communityError = nil
        let task = Task { @MainActor in
            defer { self.refreshTask = nil; self.isLoading = false }
            // Each list shows up as soon as it arrives. A failure keeps the last good one.
            async let official: Void = self.loadOfficial()
            async let unofficial: Void = self.loadCommunity()
            async let takedowns: Void = self.loadTakedowns()
            _ = await (official, unofficial, takedowns)
        }
        refreshTask = task
        await task.value
    }

    private func loadOfficial() async {
        switch await Self.load(download, CatalogFiles.feed, CatalogFiles.maxCatalogSize, CatalogFiles.parse) {
        case .success(let list): officialFeed = list; updateLists()
        case .failure(let failure): error = failure.localizedDescription
        }
    }

    private func loadCommunity() async {
        switch await Self.load(download, CatalogFiles.communityFeed, CatalogFiles.maxCommunitySize, CatalogFiles.parseCommunity) {
        case .success(let list): communityFeed = list; updateLists()
        case .failure(CatalogError.missing): break // Not published yet.
        case .failure(let failure): communityError = failure.localizedDescription
        }
    }

    private func loadTakedowns() async {
        if let list = try? await takedownFile.refresh() { apply(list) }
    }

    nonisolated private static func load(_ download: @Sendable (URL, Int) async throws -> Data, _ url: URL, _ limit: Int,
                                         _ parse: @Sendable (Data) throws -> [CatalogPlugin]) async -> Result<[CatalogPlugin], any Error> {
        do { return .success(try parse(try await download(url, limit))) } catch { return .failure(error) }
    }

    private func updateLists() {
        func offered(_ plugin: CatalogPlugin) -> Bool {
            app.runs(plugin.manifest) && !host.takedowns.contains { $0.covers(plugin.manifest) }
        }
        let official = Set(officialFeed.map(\.id))
        plugins = officialFeed.filter(offered)
        community = communityFeed.filter { !official.contains($0.id) && offered($0) }
    }

    // MARK: Takedowns

    /// The last step of `ScriptPlugins.discover`: registers what is installed under the catalog root. The cached list
    /// applies first, so a module that was taken down never starts, then a new list is fetched in the background.
    func discoverInstalled() {
        host.apply(takedownFile.cached() ?? [])
        for folder in CatalogFiles.modules(in: root) {
            guard let package = CatalogFiles.read(folder), host.manifest(package.manifest.id) == nil,
                  app.unsupportedReason(package.manifest) == nil else {
                Log.warn("plugins", "skipped catalog package \(folder.lastPathComponent)")
                continue
            }
            host.registerScript(package.manifest, at: folder, receipt: package.receipt)
        }
        host.stopFailedStart()
        if host.entries.contains(where: { $0.receipt != nil }) { watchTakedowns() }
    }

    private func watchTakedowns() {
        guard takedownWatch == nil else { return }
        let file = takedownFile
        takedownWatch = Task.detached(priority: .utility) { [weak self] in
            while !Task.isCancelled {
                if let list = await file.checkIfDue() { await self?.apply(list) }
                // Still due means offline: try again in an hour while the app stays open.
                try? await Task.sleep(for: .seconds(max(file.wait, 3600)))
            }
        }
    }

    private func apply(_ list: [Takedown]) {
        host.apply(list)
        updateLists()
    }

    // MARK: Install

    /// An unofficial module may not replace an official one or one from another repository.
    private func owns(_ plugin: CatalogPlugin, _ entry: PluginHost.Entry) -> Bool {
        guard let receipt = entry.receipt, entry.folder?.standardizedFileURL == destination(plugin).standardizedFileURL else { return false }
        return plugin.source == nil || plugin.source?.repoId == receipt.catalogSource?.repoId
    }

    public func status(_ plugin: CatalogPlugin) -> CatalogStatus {
        let new = plugin.manifest
        let entry = host.entries.first { $0.id == plugin.id }
        if let entry, !owns(plugin, entry) { return .conflict }
        guard app.unsupportedReason(new) == nil else { return .unsupported }
        guard let entry else { return .available }
        let local = entry.manifest
        // Whatever the versions say: the author of the unofficial one picks its number.
        if plugin.source == nil, entry.receipt?.catalogSource != nil { return .update }
        if CatalogFiles.older(local.version, than: new.version) { return .update }
        guard !CatalogFiles.older(new.version, than: local.version) else { return .installed }
        // Same version: an app that did not know `hosts` or `access` dropped it on install.
        return (local.hosts == nil && new.hosts?.isEmpty == false) || (local.access == nil && new.access?.isEmpty == false) ? .update : .installed
    }

    public func unsupportedReason(_ plugin: CatalogPlugin) -> String? { app.unsupportedReason(plugin.manifest) }

    /// nil: installs with one click.
    public func consent(for plugin: CatalogPlugin) -> InstallConsent? {
        let hosts = plugin.manifest.hosts ?? [], access = plugin.manifest.access ?? []
        guard let local = host.manifest(plugin.id) else {
            return plugin.source == nil ? nil : InstallConsent(plugin: plugin, isUpdate: false, hosts: hosts, access: access)
        }
        let newHosts = hosts.filter { local.hosts?.contains($0) != true }, newAccess = access.filter { local.access?.contains($0) != true }
        let service = plugin.manifest.service, newService = service == local.service ? nil : service
        return newHosts.isEmpty && newAccess.isEmpty && newService == nil ? nil
            : InstallConsent(plugin: plugin, isUpdate: true, hosts: newHosts, access: newAccess, service: newService)
    }

    private func destination(_ plugin: CatalogPlugin) -> URL {
        root.appendingPathComponent(plugin.id + ".arohaplugin", isDirectory: true)
    }

    private func lists(_ plugin: CatalogPlugin) -> Bool {
        (plugin.source == nil ? plugins : community).contains { $0.isSame(plugin) }
    }

    public func install(_ plugin: CatalogPlugin, consent: InstallConsent? = nil) async throws {
        let action = status(plugin)
        guard action == .available || action == .update, lists(plugin) else { throw CatalogError.conflict }
        if let needed = self.consent(for: plugin) {
            guard let consent, consent.plugin.isSame(plugin), consent.isUpdate == needed.isUpdate,
                  Set(needed.hosts).isSubset(of: consent.hosts), Set(needed.access).isSubset(of: consent.access),
                  needed.service == nil || needed.service == consent.service else { throw CatalogError.consent }
        }
        guard installing.insert(plugin.id).inserted else { throw CatalogError.conflict }
        defer { installing.remove(plugin.id) }
        let old = host.manifest(plugin.id)
        let source = CatalogFiles.site.appendingPathComponent(plugin.path).appendingPathComponent("main.js")
        let data = try await download(source, CatalogFiles.maxScriptSize)
        try Task.checkCancellation()
        try CatalogFiles.validateScript(data, plugin)
        // A refresh, takedown, local install, or uninstall may have happened during the fetch.
        guard lists(plugin), status(plugin) == action, host.manifest(plugin.id) == old else {
            throw CatalogError.conflict
        }
        let enabled = old == nil || host.isSwitchedOn(plugin.id)
        do {
            try CatalogFiles.stage(plugin, data: data, into: destination(plugin), replacing: old) {
                try host.installScript(plugin.manifest, at: destination(plugin), receipt: plugin.receipt, enabled: enabled)
            }
        } catch CatalogError.activation {
            if old != nil && enabled { await host.activate(plugin.id) }
            throw CatalogError.activation
        }
        watchTakedowns()
    }
}
