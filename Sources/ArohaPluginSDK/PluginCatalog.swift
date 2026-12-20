import Foundation
import Observation

public enum CatalogStatus: Equatable, Sendable {
    case available, installed, update, conflict, unsupported
}

public struct CatalogPlugin: Decodable, Identifiable, Hashable, Sendable {
    public var id: String { manifest.id }
    public let manifest: PluginManifest
    public let path: String
    public let sha256: String
}

enum CatalogError: String, Error, LocalizedError {
    case invalid = "模块目录格式不正确，请稍后重试"
    case source = "无法从 Aroha 官网获取模块，请稍后重试"
    case limit = "模块文件过大"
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
    public private(set) var plugins: [CatalogPlugin] = []
    public private(set) var isLoading = false
    public private(set) var error: String?
    public private(set) var installing: Set<String> = []

    private let host: PluginHost
    private let root: URL
    private let download: @Sendable (URL, Int) async throws -> Data
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    // No public initializer: both the feed and every download are first-party only.
    init(host: PluginHost = .shared, root: URL = ScriptPlugins.catalogRoot,
         download: @escaping @Sendable (URL, Int) async throws -> Data = CatalogFiles.download) {
        self.host = host
        self.root = root
        self.download = download
    }

    public func refresh() async {
        if let refreshTask { await refreshTask.value; return }
        isLoading = true
        error = nil
        let task = Task { @MainActor in
            defer { self.refreshTask = nil; self.isLoading = false }
            do {
                let data = try await self.download(CatalogFiles.feed, CatalogFiles.maxCatalogSize)
                self.plugins = try CatalogFiles.parse(data)
            } catch {
                // A temporary network failure does not hide the last successful list.
                self.error = error.localizedDescription
            }
        }
        refreshTask = task
        await task.value
    }

    public func status(_ plugin: CatalogPlugin) -> CatalogStatus {
        let manifest = plugin.manifest
        if let entry = host.entries.first(where: { $0.id == plugin.id }),
           entry.folder?.standardizedFileURL != destination(plugin).standardizedFileURL {
            return .conflict
        }
        guard (manifest.apiVersion ?? 1) == ScriptPlugins.apiVersion,
              (manifest.requires ?? []).allSatisfy(ScriptPlugins.capabilities.contains) else { return .unsupported }
        guard let local = host.manifest(plugin.id) else { return .available }
        return CatalogFiles.version(local.version).lexicographicallyPrecedes(CatalogFiles.version(manifest.version))
            ? .update : .installed
    }

    private func destination(_ plugin: CatalogPlugin) -> URL {
        root.appendingPathComponent(plugin.id + ".arohaplugin", isDirectory: true)
    }

    public func install(_ plugin: CatalogPlugin) async throws {
        let action = status(plugin)
        guard action == .available || action == .update, plugins.contains(plugin),
              installing.insert(plugin.id).inserted else { throw CatalogError.conflict }
        defer { installing.remove(plugin.id) }
        let old = host.manifest(plugin.id)
        let source = CatalogFiles.site.appendingPathComponent(plugin.path).appendingPathComponent("main.js")
        let data = try await download(source, CatalogFiles.maxScriptSize)
        try Task.checkCancellation()
        try CatalogFiles.validateScript(data, plugin)
        // A refresh, local install, or uninstall may have happened during the fetch.
        guard plugins.contains(plugin), status(plugin) == action, host.manifest(plugin.id) == old else {
            throw CatalogError.conflict
        }
        let enabled = old == nil || host.isEnabled(plugin.id)
        do {
            try CatalogFiles.stage(plugin, data: data, into: destination(plugin), replacing: old) {
                try host.installScript(plugin.manifest, at: destination(plugin), enabled: enabled)
            }
        } catch CatalogError.activation {
            if old != nil && enabled { await host.activate(plugin.id) }
            throw CatalogError.activation
        }
    }
}
