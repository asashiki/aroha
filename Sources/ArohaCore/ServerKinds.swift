import Foundation

/// Registers every server client implementation with `ServerManager`: Emby, Jellyfin (same MediaBrowser client) and
/// Plex (sign-in through the plex.tv PIN flow, see `PlexSignIn`).
public enum ServerKinds {
    @MainActor public static func registerAll(_ manager: ServerManager = .shared) {
        manager.register(kind: .emby, authenticator: EmbyAuthenticator(kind: .emby)) { account, token in
            EmbyClient(account: account, token: token)
        }
        manager.register(kind: .jellyfin, authenticator: EmbyAuthenticator(kind: .jellyfin)) { account, token in
            EmbyClient(account: account, token: token)
        }
        manager.register(kind: .plex, authenticator: PlexAuthenticator()) { account, token in
            PlexClient(account: account, token: token)
        }
    }
}
