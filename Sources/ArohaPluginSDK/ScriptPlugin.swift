import Foundation
import ArohaCore

/// `.arohaplugin` packages: a folder (or zip) with `manifest.json` (a `PluginManifest`, kind "script") and `main.js`,
/// run in JavaScriptCore. Installed under `~/Library/Application Support/Aroha/Plugins/<id>.arohaplugin`.
/// The JS runtime and API live in `ScriptRuntime.swift`.
public enum ScriptPlugins {
    static var catalogRoot: URL { ArohaPaths.plugins.appendingPathComponent("Catalog", isDirectory: true) }
    public static let apiVersion = 1
    public static let capabilities = ["settings", "fetch", "playback", "menu", "overlay.text", "tracks", "markers", "mpv", "video.filters"]

    /// Finds installed script plugins and registers them with the host (not activated).
    @MainActor public static func discover(host: PluginHost = .shared) {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: ArohaPaths.plugins, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.pathExtension == "arohaplugin" {
            registerFolder(folder, host: host)
        }
        discoverCatalog(in: catalogRoot, host: host)
    }

    @MainActor static func discoverCatalog(in root: URL, host: PluginHost) {
        guard let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.pathExtension == "arohaplugin" {
            guard let m = CatalogFiles.read(folder), host.manifest(m.id) == nil else { continue }
            registerFolder(folder, host: host)
        }
    }

    @MainActor private static func readManifest(_ folder: URL, host: PluginHost) throws -> PluginManifest {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              var manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
              !manifest.id.isEmpty,
              FileManager.default.isReadableFile(atPath: folder.appendingPathComponent("main.js").path) else {
            throw MediaServerError.decoding("manifest.json / main.js")
        }
        guard (manifest.apiVersion ?? 1) == apiVersion,
              (manifest.requires ?? []).allSatisfy(capabilities.contains) else {
            throw MediaServerError.unsupported("插件要求的接口版本或能力不可用")
        }
        if host.manifest(manifest.id) != nil && !host.canUninstall(manifest.id) {
            throw MediaServerError.unsupported("不能替换内置模块")
        }
        manifest.kind = .script
        return manifest
    }

    @MainActor @discardableResult
    static func registerFolder(_ folder: URL, host: PluginHost) -> PluginManifest? {
        guard let m = try? readManifest(folder, host: host) else {
            Log.warn("plugins", "bad or incompatible plugin package \(folder.lastPathComponent)")
            return nil
        }
        host.register(manifest: m, folder: folder, make: { ScriptPlugin(manifest: m, folder: folder) })
        return m
    }

    /// Keep the previous local package until the replacement starts successfully.
    @MainActor public static func install(from source: URL, host: PluginHost = .shared) throws -> PluginManifest {
        let values = try source.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard source.pathExtension == "arohaplugin", values.isDirectory == true, values.isSymbolicLink != true else {
            throw MediaServerError.unsupported("请选择 .arohaplugin 插件文件夹")
        }
        let candidate = try readManifest(source, host: host)
        let old = host.entries.first { $0.id == candidate.id }
        let dest = ArohaPaths.plugins.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        guard source.resolvingSymlinksInPath() != dest.resolvingSymlinksInPath() else {
            throw MediaServerError.unsupported("此插件已安装")
        }
        if let old {
            guard old.folder?.standardizedFileURL == dest.standardizedFileURL,
                  try dest.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true,
                  try readManifest(dest, host: host) == old.manifest else {
                throw MediaServerError.unsupported("已有相同 ID 的模块，请先卸载原版本")
            }
        }
        let enabled = old == nil ? candidate.enabledByDefault : host.isEnabled(candidate.id)
        do {
            try CatalogFiles.exchange(into: dest, replacing: old != nil, prepare: { staging in
                try FileManager.default.copyItem(at: source, to: staging)
                guard try readManifest(staging, host: host) == candidate else { throw CatalogError.conflict }
            }) {
                try host.installScript(candidate, at: dest, enabled: enabled)
            }
        } catch CatalogError.activation {
            if let old, enabled { try host.installScript(old.manifest, at: dest, enabled: true) }
            throw CatalogError.activation
        }
        return candidate
    }
}
