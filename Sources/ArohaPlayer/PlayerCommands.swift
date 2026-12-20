import Foundation
import ArohaCore

// CONTRACT: command surface of `PlayerModel`. Bodies are filled in by the player module (stubs until then).
public extension PlayerModel {
    /// Load and play. Resolves plugins' track providers, emits `.willLoad` before `loadfile` (so plugins can set
    /// options) and `.started` on the first frame.
    func load(_ request: PlaybackRequest) { _load(request) }
    func stop() { _stop() }
    func play() { _setPaused(false) }
    func pause() { _setPaused(true) }
    func togglePause() { _setPaused(!isPaused) }
    func seek(to seconds: Double) { _seek(to: seconds, relative: false) }
    func seek(by seconds: Double) { _seek(to: seconds, relative: true) }
    func setSpeed(_ value: Double) { _setProperty("speed", value) }
    func setVolume(_ value: Double) { _setProperty("volume", value) }
    func toggleMute() { _setProperty("mute", !isMuted) }
    /// nil = off (subtitles) / auto.
    func selectTrack(_ kind: Track.Kind, id: Int?) { _selectTrack(kind, id: id) }
    func addExternal(_ track: ExternalTrack) { _addExternal(track) }
    func skipActiveMarker() { if activeMarker != nil { performEpisodeAction() } }

    // Low-level mpv access for plugins (quality shaders, filters, danmaku timing …). All async, never block.
    /// Set an mpv option/property by name (string form, like mpv.conf). Safe before and during playback.
    func setProperty(_ name: String, _ value: String) { _setPropertyString(name, value) }
    /// Run an mpv command (`["change-list", "glsl-shaders", "set", "…"]`).
    func command(_ args: [String]) { _command(args) }
    /// Read a property once (string form). nil when unavailable.
    func property(_ name: String) async -> String? { await _getProperty(name) }
    /// Observe a property; the handler runs on the main actor with the string value on every change.
    @discardableResult
    func observe(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) -> UUID { _observe(name, handler) }
    func unobserve(_ id: UUID) { _unobserve(id) }

    /// Screenshot to `~/Pictures/Aroha` (or the configured folder). Returns the file URL.
    func screenshot(includeSubtitles: Bool) async -> URL? { await _screenshot(includeSubtitles: includeSubtitles) }
}
