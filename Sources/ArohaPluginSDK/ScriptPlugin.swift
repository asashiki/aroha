import Foundation
import ArohaCore

/// `.arohaplugin` packages: a folder (or zip) with `manifest.json` (a `PluginManifest`, kind "script") and `main.js`,
/// run in JavaScriptCore. Installed under `~/Library/Application Support/Aroha/Plugins/<id>.arohaplugin`.
/// The JS runtime and API live in `ScriptRuntime.swift`.
public enum ScriptPlugins {
    static var catalogRoot: URL { ArohaPaths.plugins.appendingPathComponent("Catalog", isDirectory: true) }
    public static let apiVersion = 1
    public static let capabilities = ["settings", "fetch", "playback", "menu", "overlay.text", "tracks", "markers", "mpv"]

    /// Bundled scripts can be toggled like user scripts. Their files are part of the signed app.
    @MainActor public static func discoverBundled(host: PluginHost = .shared) {
        guard let root = Bundle.main.resourceURL?.appendingPathComponent("Plugins"),
              let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.pathExtension == "arohaplugin" {
            registerFolder(folder, host: host, bundled: true)
        }
    }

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
    static func registerFolder(_ folder: URL, host: PluginHost, bundled: Bool = false) -> PluginManifest? {
        guard let m = try? readManifest(folder, host: host) else {
            Log.warn("plugins", "bad or incompatible plugin package \(folder.lastPathComponent)")
            return nil
        }
        host.register(manifest: m, folder: bundled ? nil : folder, make: { ScriptPlugin(manifest: m, folder: folder) })
        return m
    }

    /// Copies a `.arohaplugin` folder into the plugins folder and registers it (hot: no restart).
    @MainActor public static func install(from source: URL, host: PluginHost = .shared) throws -> PluginManifest {
        let candidate = try readManifest(source, host: host)
        guard source.pathExtension == "arohaplugin",
              !host.entries.contains(where: { $0.id == candidate.id && $0.folder?.deletingLastPathComponent().standardizedFileURL == catalogRoot.standardizedFileURL }) else {
            throw MediaServerError.unsupported("不能替换从模块目录安装的插件")
        }
        let dest = ArohaPaths.plugins.appendingPathComponent(source.lastPathComponent)
        guard source.resolvingSymlinksInPath() != dest.resolvingSymlinksInPath() else {
            throw MediaServerError.unsupported("此插件已安装")
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: source, to: dest)
        guard let m = registerFolder(dest, host: host) else {
            throw MediaServerError.decoding("manifest.json")
        }
        return m
    }
}
