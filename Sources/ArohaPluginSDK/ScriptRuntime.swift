import Foundation
import JavaScriptCore
import ArohaCore
import ArohaPlayer

/// A script plugin instance. STUB: the runtime (JS API: aroha.menu / aroha.onPlayback / aroha.fetch / aroha.settings /
/// aroha.toast / aroha.player) is implemented by the plugins work package.
@MainActor
final class ScriptPlugin: ArohaPlugin {
    let manifest: PluginManifest
    let folder: URL
    init(manifest: PluginManifest, folder: URL) { self.manifest = manifest; self.folder = folder }
    func activate(_ context: PluginContext) async {}
}
