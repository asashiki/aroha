import Foundation
import ArohaCore

/// `.arohaplugin` packages: a folder (or zip) with `manifest.json` (a `PluginManifest`, kind "script") and `main.js`,
/// run in JavaScriptCore. Installed under `~/Library/Application Support/Aroha/Plugins/<id>.arohaplugin`.
/// The JS runtime and API live in `ScriptRuntime.swift`.
public enum ScriptPlugins {
    /// Finds installed script plugins and registers them with the host (not activated).
    @MainActor public static func discover(host: PluginHost = .shared) {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: ArohaPaths.plugins, includingPropertiesForKeys: nil) else { return }
        for folder in folders where folder.pathExtension == "arohaplugin" {
            registerFolder(folder, host: host)
        }
    }

    @MainActor @discardableResult
    static func registerFolder(_ folder: URL, host: PluginHost) -> PluginManifest? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              var manifest = try? JSONDecoder().decode(PluginManifest.self, from: data) else {
            Log.warn("plugins", "bad plugin package \(folder.lastPathComponent)")
            return nil
        }
        manifest.kind = .script
        let m = manifest
        host.register(manifest: m, folder: folder, make: { ScriptPlugin(manifest: m, folder: folder) })
        return m
    }

    /// Copies a `.arohaplugin` folder into the plugins folder and registers it (hot: no restart).
    @MainActor public static func install(from source: URL, host: PluginHost = .shared) throws -> PluginManifest {
        let dest = ArohaPaths.plugins.appendingPathComponent(source.lastPathComponent)
        let fm = FileManager.default
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        try fm.copyItem(at: source, to: dest)
        guard let m = registerFolder(dest, host: host) else {
            throw MediaServerError.decoding("manifest.json")
        }
        return m
    }
}
