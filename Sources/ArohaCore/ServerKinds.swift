import Foundation

/// Registers every server client implementation with `ServerManager`. CONTRACT: the core work package fills this in
/// (Emby, Jellyfin, Plex).
public enum ServerKinds {
    @MainActor public static func registerAll(_ manager: ServerManager = .shared) {
    }
}
