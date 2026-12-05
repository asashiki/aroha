import Foundation

/// Non-secret description of a connected server (persisted in servers.json; the token is in the Keychain).
public struct EmbyServer: Codable, Equatable, Sendable, Identifiable {
    public var id: String          // Emby ServerId
    public var name: String
    public var url: String         // base URL, no trailing slash
    public var userId: String
    public var userName: String
    /// Keychain account holding this server's token (not secret). A fresh account per login means writes
    /// never need to touch — and wait on permission for — an item created by an older ad-hoc build.
    public var tokenRef: String?
    public init(id: String, name: String, url: String, userId: String, userName: String) {
        self.id = id; self.name = name; self.url = url; self.userId = userId; self.userName = userName
    }
}

/// The subset of Emby's BaseItemDto that the M1 UI needs. Unknown fields are ignored.
public struct EmbyItem: Codable, Equatable, Sendable, Identifiable, Hashable {
    public var Id: String
    public var Name: String?
    public var `Type`: String?
    public var SeriesId: String?
    public var SeriesName: String?
    public var SeasonId: String?
    public var SeasonName: String?
    public var IndexNumber: Int?
    public var ParentIndexNumber: Int?
    public var ProductionYear: Int?
    public var Overview: String?
    public var RunTimeTicks: Int64?
    public var ImageTags: [String: String]?
    public var BackdropImageTags: [String]?
    public var ParentBackdropItemId: String?
    public var ParentBackdropImageTags: [String]?
    public var ParentThumbItemId: String?
    public var ParentThumbImageTag: String?
    public var SeriesPrimaryImageTag: String?
    public var UserData: UserDataDto?

    public struct UserDataDto: Codable, Equatable, Sendable, Hashable {
        public var PlaybackPositionTicks: Int64?
        public var PlayedPercentage: Double?
        public var Played: Bool?
    }

    public var id: String { Id }
    public var isEpisode: Bool { Type == "Episode" }
    public var isSeries: Bool { Type == "Series" }
    public var isPlayable: Bool { ["Episode", "Movie", "Video", "MusicVideo"].contains(Type ?? "") }
    public var resumeSeconds: Double { Double(UserData?.PlaybackPositionTicks ?? 0) / 10_000_000 }
    public var progress: Double {
        if let p = UserData?.PlayedPercentage { return p / 100 }
        guard let r = RunTimeTicks, r > 0, let pos = UserData?.PlaybackPositionTicks else { return 0 }
        return Double(pos) / Double(r)
    }
    public var displayTitle: String {
        if isEpisode {
            let ep = IndexNumber.map { "第 \($0) 话" } ?? ""
            return [SeriesName, ep].compactMap { $0 }.joined(separator: " · ")
        }
        return Name ?? "未命名"
    }
    public var subtitle: String {
        if isEpisode { return Name ?? "" }
        return ProductionYear.map(String.init) ?? ""
    }
}

public struct ItemsPage: Codable, Sendable { public var Items: [EmbyItem]; public var TotalRecordCount: Int? }

/// The home screen snapshot drawn from SQLite before any network call.
public struct HomeSnapshot: Codable, Sendable {
    public var resume: [EmbyItem] = []
    public var latest: [EmbyItem] = []
    public var views: [EmbyItem]?          // 媒体库入口（旧快照没有这个键）
    public var updated: Date?
    public init() {}
}

public struct LibraryPage: Codable, Sendable {
    public var view: EmbyItem
    public var items: [EmbyItem]
    public var total: Int?
    public init(view: EmbyItem, items: [EmbyItem], total: Int? = nil) { self.view = view; self.items = items; self.total = total }
}

public struct SeriesDetail: Codable, Sendable {
    public var series: EmbyItem
    public var seasons: [EmbyItem]
    public var episodes: [String: [EmbyItem]]   // seasonId → episodes
    public var updated: Date?
}

public enum ImageKind: String, Sendable { case primary = "Primary", backdrop = "Backdrop", thumb = "Thumb" }

public struct ImageRef: Hashable, Sendable {
    public var itemId: String, kind: ImageKind, tag: String, maxWidth: Int
    /// Cache key: host-less path + tag + size class, so LAN / WAN routes share one cache.
    public var cacheKey: String { "\(itemId)_\(kind.rawValue)_\(tag)_w\(maxWidth)" }
    public func path() -> String { "/Items/\(itemId)/Images/\(kind.rawValue)?tag=\(tag)&maxWidth=\(maxWidth)&quality=90" }
}

extension EmbyItem {
    public func poster(_ w: Int = 360) -> ImageRef? {
        if !isEpisode, let t = ImageTags?["Primary"] { return ImageRef(itemId: Id, kind: .primary, tag: t, maxWidth: w) }
        if let sid = SeriesId, let t = SeriesPrimaryImageTag { return ImageRef(itemId: sid, kind: .primary, tag: t, maxWidth: w) }
        if let t = ImageTags?["Primary"] { return ImageRef(itemId: Id, kind: .primary, tag: t, maxWidth: w) }
        return nil
    }
    /// 16:9 still for "continue watching" rows and episode lists.
    public func still(_ w: Int = 560) -> ImageRef? {
        if isEpisode, let t = ImageTags?["Primary"] { return ImageRef(itemId: Id, kind: .primary, tag: t, maxWidth: w) }
        if let t = ImageTags?["Thumb"] { return ImageRef(itemId: Id, kind: .thumb, tag: t, maxWidth: w) }
        if let id = ParentThumbItemId, let t = ParentThumbImageTag { return ImageRef(itemId: id, kind: .thumb, tag: t, maxWidth: w) }
        return backdrop(w)
    }
    public func backdrop(_ w: Int = 1280) -> ImageRef? {
        if let t = BackdropImageTags?.first { return ImageRef(itemId: Id, kind: .backdrop, tag: t, maxWidth: w) }
        if let id = ParentBackdropItemId, let t = ParentBackdropImageTags?.first { return ImageRef(itemId: id, kind: .backdrop, tag: t, maxWidth: w) }
        return nil
    }
}
