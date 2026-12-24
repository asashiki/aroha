import AppKit
import Foundation
import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// Navigation from plugin pages into the app. The SDK has no "open this item" call yet, so this posts
/// `aroha.openItem` (userInfo: `serverId`, `itemId`, optional `seasonId`) for the shell to route; when nothing is
/// listening the caller can fall back to playing.
@MainActor
enum CommunityNav {
    static let openItem = Notification.Name("aroha.openItem")

    static func open(serverId: String, itemId: String, seasonId: String? = nil) {
        var info: [String: String] = ["serverId": serverId, "itemId": itemId]
        if let seasonId { info["seasonId"] = seasonId }
        NotificationCenter.default.post(name: openItem, object: nil, userInfo: info)
    }

    /// Same scoped resume decision as the detail page, even when the server suggests a different season.
    static func playNext(serverId: String, seriesId: String, seasonId: String?) async -> String? {
        guard let client = ServerManager.shared.client(serverId) else { return "服务器未登录" }
        do {
            async let suggestion = try? client.nextUp(seriesId: seriesId).first
            let episodes = try await client.episodes(seriesId: seriesId, seasonId: seasonId)
            let works = WorkStore.shared
            works.noteServerState(episodes)
            let merged = episodes.map { item in
                var item = item
                item.user = works.state(of: item, server: item.user)
                return item
            }
            let suggested = await suggestion
            let choice = (Rewatch.current(in: merged) ?? EpisodeContinuation.next(in: merged, suggested: suggested))?.ref
            guard let next = episodes.first(where: { $0.ref == choice }) ?? episodes.first else { return "没有可播放的剧集" }
            try await PlaybackLauncher.shared.play(next)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    static func openWeb(_ s: String) {
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }
}
