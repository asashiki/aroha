#if os(iOS)
import AVFoundation

/// The phone's audio session: what a film needs of it, and its end. mpv only activates it. While the microphone is open,
/// the voice component has it record, and gives it back afterwards.
@MainActor public enum PhoneSound {
    static var hasFilm = false { didSet { if hasFilm != oldValue { update() } } }
    /// In a room, where friends may talk without a film.
    public static var hasFriends = false { didSet { if hasFriends != oldValue { update() } } }
    private static var ending: Task<Void, Never>?

    /// Nothing plays yet, so what other apps play goes on.
    public static func prepare() { set(.mixWithOthers) }

    static func update() {
        ending?.cancel()
        ending = nil
        if hasFilm { return set([]) }
        guard !hasFriends else { return }
        // mpv and the voice component let go a moment later, and the next film may follow at once.
        ending = Task {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            set(.mixWithOthers)
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private static func set(_ options: AVAudioSession.CategoryOptions) {
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord { try? session.setCategory(.playback, mode: .moviePlayback, options: options) }
    }
}
#endif
