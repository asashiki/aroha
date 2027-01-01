import Foundation
import ArohaCore

/// What `platforms` and `minAppVersion` are compared with.
struct AppInfo: Sendable {
    var platform: String
    /// nil on the command line: no limit.
    var version: String?

    #if os(iOS)
    private static let platform = "ios"
    #else
    private static let platform = "macos"
    #endif
    static let current = AppInfo(platform: platform,
                                 version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)

    /// What only a Mac has: programs beside the app, and the engine that the filters are for.
    private static let macOnly: Set = ["service", "video.filters"]
    func runs(_ m: PluginManifest) -> Bool {
        m.platforms?.contains(platform) != false && (platform == "macos" || m.service == nil && Self.macOnly.isDisjoint(with: m.requires ?? []))
    }

    /// nil when this app can run the module.
    func unsupportedReason(_ m: PluginManifest) -> String? {
        guard runs(m) else { return "不支持此平台" }
        // A beta already has what its release will have: 2.1.0-beta.1 counts as 2.1.0.
        if let least = m.minAppVersion, let release = version?.split(separator: "-").first,
           CatalogFiles.older(String(release), than: least) { return "需要 Aroha \(least)" }
        guard (m.apiVersion ?? 1) == ScriptPlugins.apiVersion,
              (m.requires ?? []).allSatisfy(ScriptPlugins.capabilities.contains),
              (m.access ?? []).allSatisfy(ScriptPlugins.access.contains),
              (m.ai ?? []).allSatisfy(ScriptAI.uses.contains),
              m.service.map({ ScriptPlugins.services[$0] != nil }) != false else { return "需要更新 Aroha" }
        return nil
    }
}

private struct PackageError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// `.arohaplugin` packages: a folder (or zip) with `manifest.json` (a `PluginManifest`, kind "script") and `main.js`,
/// run in JavaScriptCore. Installed under `~/Library/Application Support/Aroha/Plugins/<id>.arohaplugin`.
/// The JS runtime and API live in `ScriptRuntime.swift`.
public enum ScriptPlugins {
    static var catalogRoot: URL { ArohaPaths.plugins.appendingPathComponent("Catalog", isDirectory: true) }
    public static let apiVersion = 1
    public static let capabilities = ["settings", "fetch", "playback", "menu", "overlay.text", "tracks", "markers", "mpv", "video.filters", "pages", "service",
                                      "ai", "subtitles", "danmaku", "cache", "actions", "skins", "player.buttons", "home", "detail"]
    /// What a manifest's `access` may name.
    static let access = ["library", "history"]
    /// What a manifest's `service` may name, and the official module it is for.
    static let services = ["ani-rss": "aroha.anirss"]

    /// Finds installed script plugins and registers them with the host (not activated).
    @MainActor public static func discover() {
        for folder in CatalogFiles.modules(in: ArohaPaths.plugins) { registerFolder(folder, host: .shared) }
        PluginCatalog.shared.discoverInstalled()
    }

    @MainActor private static func readManifest(_ folder: URL, host: PluginHost) throws -> PluginManifest {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              var manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
              !manifest.id.isEmpty,
              FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("main.js").path) else {
            throw PackageError("manifest.json 或 main.js 无法读取")
        }
        guard HostAccess.valid(manifest) else {
            throw PackageError("manifest.json 里的 hosts、access、service、ai、platforms 或 minAppVersion 写法不对")
        }
        if let reason = AppInfo.current.unsupportedReason(manifest) { throw PackageError(reason) }
        if host.manifest(manifest.id) != nil && !host.canUninstall(manifest.id) {
            throw PackageError("不能替换内置模块")
        }
        // Never by the files in the folder: whatever receipt they carry was not written by this app.
        guard manifest.service == nil || host.allowsService(manifest, nil), manifest.ai == nil || host.allowsAI(manifest, nil) else {
            throw PackageError("这个模块只能从「发现」里安装")
        }
        manifest.kind = .script
        return manifest
    }

    @MainActor @discardableResult
    static func registerFolder(_ folder: URL, host: PluginHost) -> PluginManifest? {
        do {
            let m = try readManifest(folder, host: host)
            host.registerScript(m, at: folder, receipt: nil)
            return m
        } catch {
            Log.warn("plugins", "skipped \(folder.lastPathComponent): \(error.localizedDescription)")
            return nil
        }
    }

    /// Keep the previous local package until the replacement starts successfully.
    @MainActor public static func install(from source: URL, host: PluginHost = .shared) throws -> PluginManifest {
        let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard source.pathExtension == "arohaplugin", values.isDirectory == true, values.isSymbolicLink != true else {
            throw PackageError("请选择 .arohaplugin 插件文件夹")
        }
        let candidate = try readManifest(source, host: host)
        let old = host.entries.first { $0.id == candidate.id }
        let dest = ArohaPaths.plugins.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard source.resolvingSymlinksInPath() != dest.resolvingSymlinksInPath() else {
            throw PackageError("此插件已安装")
        }
        if let old {
            guard old.folder?.standardizedFileURL == dest.standardizedFileURL,
                  try dest.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  try readManifest(dest, host: host) == old.manifest else {
                throw PackageError("已有相同 ID 的模块，请先卸载原版本")
            }
        }
        let enabled = old == nil ? candidate.enabledByDefault : host.isEnabled(candidate.id)
        do {
            try CatalogFiles.exchange(into: dest, replacing: old != nil, prepare: { staging in
                try FileManager.default.copyItem(at: source, to: staging)
                guard try readManifest(staging, host: host) == candidate else { throw CatalogError.conflict }
            }) {
                try host.installScript(candidate, at: dest, receipt: nil, enabled: enabled)
            }
        } catch CatalogError.activation {
            if let old, enabled { try host.installScript(old.manifest, at: dest, receipt: nil, enabled: true) }
            throw CatalogError.activation
        }
        return candidate
    }
}
