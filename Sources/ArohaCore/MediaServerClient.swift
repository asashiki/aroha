import Foundation

public enum MediaServerError: Error, LocalizedError, Sendable {
    case notSignedIn
    case badURL(String)
    case http(Int, String?)
    case network(String)
    case decoding(String)
    case unsupported(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn: "未登录"
        case .badURL(let u): "地址无效：\(u)"
        case .http(let code, let msg): "服务器返回 \(code)\(msg.map { "：\($0)" } ?? "")"
        case .network(let m): "网络错误：\(m)"
        case .decoding(let m): "数据解析失败：\(m)"
        case .unsupported(let m): "此服务器不支持：\(m)"
        }
    }
}

/// Live TV guide entry.
public struct GuideProgram: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var channelId: String
    public var title: String
    public var overview: String?
    public var start: Date
    public var end: Date
    public init(id: String, channelId: String, title: String, overview: String?, start: Date, end: Date) {
        self.id = id; self.channelId = channelId; self.title = title; self.overview = overview; self.start = start; self.end = end
    }
}

/// One media server, signed in. Every server kind (Emby, Jellyfin, Plex) implements this; the UI never knows which.
/// Implementations are actors or otherwise Sendable; every call may throw `MediaServerError`.
public protocol MediaServerClient: Sendable {
    var account: ServerAccount { get }

    // Browsing
    func libraries() async throws -> [Library]
    func homeSections() async throws -> [HomeSection]
    func items(_ query: ItemQuery) async throws -> ItemPage
    func item(_ id: String) async throws -> MediaItem
    func children(of id: String) async throws -> [MediaItem]
    func seasons(seriesId: String) async throws -> [MediaItem]
    func episodes(seriesId: String, seasonId: String?) async throws -> [MediaItem]
    func nextUp(seriesId: String?) async throws -> [MediaItem]
    func similar(to id: String) async throws -> [MediaItem]
    func search(_ term: String, limit: Int) async throws -> [MediaItem]
    func genres(parentId: String?) async throws -> [String]
    /// Provider ids of a series, nil when they could not be fetched.
    func seriesProviderIds(_ seriesId: String) async -> [String: String]?

    // Images
    /// Absolute URL for an item image; `tag` from `MediaItem.images` / `backdrops`. `maxWidth` in pixels.
    func imageURL(itemId: String, kind: ImageKind, tag: String?, index: Int, maxWidth: Int?) -> URL?
    func personImageURL(_ person: Person, maxWidth: Int?) -> URL?

    // Playback
    func playbackSource(for item: MediaItem, startPosition: Double?, audioStream: Int?, subtitleStream: Int?) async throws -> PlaybackSource
    func report(_ report: PlaybackReport, source: PlaybackSource, position: Double, paused: Bool) async
    func setPlayed(_ itemId: String, _ played: Bool) async throws
    func setFavorite(_ itemId: String, _ favorite: Bool) async throws

    // Live TV (empty arrays when the server has none)
    func liveChannels() async throws -> [MediaItem]
    func guide(channelIds: [String], from: Date, to: Date) async throws -> [GuideProgram]
}

public extension MediaServerClient {
    func imageURL(for item: MediaItem, kind: ImageKind, maxWidth: Int? = nil) -> URL? {
        if let tag = item.images[kind] {
            return imageURL(itemId: item.ref.itemId, kind: kind, tag: tag, index: 0, maxWidth: maxWidth)
        }
        if kind == .backdrop, let tag = item.backdrops.first {
            return imageURL(itemId: item.ref.itemId, kind: .backdrop, tag: tag, index: 0, maxWidth: maxWidth)
        }
        if let fallback = item.imageFallbackItemId, let tag = item.imageFallbackTags[kind] {
            return imageURL(itemId: fallback, kind: kind, tag: tag, index: 0, maxWidth: maxWidth)
        }
        return nil
    }

    func liveChannels() async throws -> [MediaItem] { [] }
    func guide(channelIds: [String], from: Date, to: Date) async throws -> [GuideProgram] { [] }
    func seriesProviderIds(_ seriesId: String) async -> [String: String]? {
        try? await item(seriesId).providerIds
    }

    /// Series ids for an episode; nil for anything else.
    internal func seriesProviderIds(of item: MediaItem) async -> [String: String]? {
        guard item.kind == .episode, let seriesId = item.seriesId else { return nil }
        return await seriesProviderIds(seriesId)
    }
}

/// Signs in to a server of one kind. Returns the account and the access token (the caller stores the token).
public protocol MediaServerAuthenticator: Sendable {
    var kind: ServerKind { get }
    func signIn(url: String, user: String, password: String) async throws -> (ServerAccount, token: String)
}
