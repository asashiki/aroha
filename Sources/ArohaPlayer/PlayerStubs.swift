import Foundation
import ArohaCore

// TEMPORARY stubs so dependents compile while the engine is written. The player module replaces this file.
final class MpvEngine {}

extension PlayerModel {
    func _load(_ request: PlaybackRequest) { self.request = request }
    func _stop() { request = nil }
    func _setPaused(_ paused: Bool) { isPaused = paused }
    func _seek(to seconds: Double, relative: Bool) {}
    func _setProperty(_ name: String, _ value: Any) {}
    func _selectTrack(_ kind: Track.Kind, id: Int?) {}
    func _addExternal(_ track: ExternalTrack) {}
    func _setPropertyString(_ name: String, _ value: String) {}
    func _command(_ args: [String]) {}
    func _getProperty(_ name: String) async -> String? { nil }
    func _observe(_ name: String, _ handler: @escaping @MainActor (String?) -> Void) -> UUID { UUID() }
    func _unobserve(_ id: UUID) {}
    func _screenshot(includeSubtitles: Bool) async -> URL? { nil }
}
