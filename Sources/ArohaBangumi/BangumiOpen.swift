import ArohaCore
import ArohaPlayer
import ArohaPluginSDK

/// Opening a subject in the library.
@MainActor
public enum BangumiOpen {
    /// Opens the library series of a subject on its season: in the copy the user picked, else in the first that is certain.
    /// A season not settled within ~4 s (unsure, blocked by an older link, or the server slow or failing) is never guessed:
    /// the series opens, even for `play`, and the user picks. Returns what went wrong.
    public static func open(_ s: BangumiSubject, hit explicitHit: BangumiLibraryIndex.Hit? = nil, play: Bool = false) async -> String? {
        let index = BangumiLibraryIndex.shared
        if index.entries.isEmpty { await index.refresh() }
        let hits = index.matches(s)
        guard let first = explicitHit ?? BangumiLibraryIndex.certain(hits).first ?? hits.first else { return "媒体库里没有「\(s.display)」" }
        let copy: (hit: BangumiLibraryIndex.Hit, season: String)? = await withTaskGroup(of: (BangumiLibraryIndex.Hit, String)?.self) { g in
            g.addTask {
                guard let hit = explicitHit else { return await BangumiStore.shared.copy(of: s) }
                return await index.season(for: hit, subject: s).map { (hit, $0.id) }
            }
            g.addTask { try? await Task.sleep(for: .seconds(4)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first
        }
        let hit = copy?.hit ?? first
        if play, let season = copy?.season { return await playNext(hit, season: season) }
        LibraryLocation(serverId: hit.serverId, itemId: hit.series, seasonId: copy?.season).open()
        return nil
    }

    public static func serverName(_ serverId: String) -> String {
        ServerManager.shared.accounts.first { $0.id == serverId }?.effectiveName ?? serverId
    }

    /// Same scoped resume decision as the detail page, even when the server suggests a different season.
    private static func playNext(_ hit: BangumiLibraryIndex.Hit, season: String) async -> String? {
        guard let client = ServerManager.shared.client(hit.serverId) else { return "服务器未登录" }
        do {
            async let suggestion = try? client.nextUp(seriesId: hit.series).first
            let episodes = try await client.episodes(seriesId: hit.series, seasonId: season)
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
            PlayerModel.shared.bringForward()
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
