import Foundation
import ArohaCore

// CONTRACT: command surface of `PlayerModel`. Bodies are filled in by the player module (stubs until then).
public extension PlayerModel {
    /// Load and play. Resolves plugins' track providers, emits `.willLoad` before `loadfile` (so plugins can set
    /// options) and `.started` on the first frame.
    /// In a room this is the open film from another source: it goes on where the room is, when the room says so.
    func load(_ request: PlaybackRequest) {
        guard let place = room?.place else { return _load(request) }
        var request = request
        request.startPosition = place
        _load(request, paused: true)
    }
    func stop() { _stop() }

    // What the viewer does. In a room it is for everyone: it goes to the room, and the room moves this player. Whatever
    // the room orders, and whatever the player does by itself, calls the `_` methods.
    func play() {
        guard let steering else { return _setPaused(false) }
        // From the start only when everybody's ending is over and no next episode is about to come.
        if phase == .ended, room?.playsAgain != false { steering.act(.seek(0)) }
        steering.act(.play)
    }
    func pause() { if let steering { steering.act(.pause) } else { _setPaused(true) } }
    func togglePause() { if showsPlay { play() } else { pause() } }
    /// What the play button offers. In a room that waits, the player stands still although nobody paused. While the
    /// room's time is unknown, commands reach only this player.
    var showsPlay: Bool {
        guard let steering, steering.position != nil, let state = steering.state else { return phase == .ended || isPaused }
        if phase == .ended, room?.playsAgain == true { return true }
        return state.paused
    }
    func seek(to seconds: Double) {
        guard let steering else { return _seek(to: seconds, relative: false) }
        if let target = aim(at: seconds) { steering.act(.seek(target)) }
    }
    func seek(by seconds: Double) {
        guard let steering else { return _seek(to: seconds, relative: true) }
        // The room is where the last press aimed, even when the player has not got there yet. It may be past the end.
        let place = steering.position ?? position
        if let target = aim(at: (duration > 0 ? min(place, duration) : place) + seconds) { steering.act(.seek(target)) }
    }
    func setSpeed(_ value: Double) {
        guard let steering else { return _setProperty("speed", value) }
        if value.isFinite { steering.act(.speed(min(max(value, 0.25), 4))) }
    }

    func setVolume(_ value: Double) { _setProperty("volume", value) }
    func toggleMute() { _setProperty("mute", !isMuted) }
    /// nil = off (subtitles) / auto.
    func selectTrack(_ kind: Track.Kind, id: Int?) { _selectTrack(kind, id: id) }
    func addExternal(_ track: ExternalTrack) { _addExternal(track) }
    func skipActiveMarker() { if activeMarker != nil { performEpisodeAction() } }

    // Low-level mpv access for plugins (quality shaders, filters, danmaku timing …). All async, never block.
    /// Set an mpv option/property by name (string form, like mpv.conf). Safe before and during playback.
    func setProperty(_ name: String, _ value: String) { if !roomTakes(["set", name, value]) { _setPropertyString(name, value) } }
    /// Run an mpv command (`["change-list", "glsl-shaders", "set", "…"]`).
    func command(_ args: [String]) { if !roomTakes(args) { _command(args) } }
    /// Read a property once (string form). nil when unavailable.
    func property(_ name: String) async -> String? { await _getProperty(name) }
    /// Observe a property; the handler runs on the main actor with the string value on every change.
    @discardableResult
    func observe(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) -> UUID { _observe(name, handler) }
    func unobserve(_ id: UUID) { _unobserve(id) }

    /// Screenshot to `~/Pictures/Aroha` (or the configured folder). Returns the file URL. `ago`: seconds to go back, as far
    /// as `keepsRecentPictures` reaches.
    func screenshot(includeSubtitles: Bool, ago: Double = 0) async -> URL? { await _screenshot(includeSubtitles: includeSubtitles, ago: ago) }
}
