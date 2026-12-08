import Foundation
import ArohaCore

/// CONTRACT: how the UI starts playback. Resolves the server's `PlaybackSource`, applies resume, builds the
/// `PlaybackRequest`, loads it into `PlayerModel.shared`, reports progress to the server, marks played, and queues the
/// next episode. The player work package implements it.
@MainActor
public final class PlaybackLauncher {
    public static let shared = PlaybackLauncher()
    public init() {}

    /// Play a server item. `resume`: nil = follow the user's setting, true/false = force.
    public func play(_ item: MediaItem, resume: Bool? = nil) async throws {}
    /// Play a local file (drag-and-drop / Open…).
    public func playFile(_ url: URL) {}
    /// Play a list in order (album, playlist, season) starting at `index`.
    public func play(queue: [MediaItem], startAt index: Int) async throws {}
}
