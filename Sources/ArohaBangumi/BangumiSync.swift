import ArohaCore
import ArohaPluginSDK

extension BangumiStore {
    /// What the module does while it is on, whatever its pages look like: it tells other modules what is being followed, and
    /// Bangumi what was watched.
    public func run(in context: PluginContext) {
        context.add(Watchlist(id: "aroha.bangumi.watching", works: { self.followed }, episodes: { await self.episodeCount($0) },
                              locate: { await self.locate($0) }, noteWatched: { await self.noteWatched($0) },
                              linkCopies: { await self.linkCopies(of: $0) }))

        // Finished in Aroha, or marked by hand. On disk first; sending must not hold up the next one.
        let changes = WorkStore.shared.watchChanges(), settings = context.settings
        context.task { [weak context] in
            for await change in changes {
                guard change.isManual || settings.bool("autoMark", default: true) else { continue }
                await self.queue(change)
                context?.task { await self.flushPending() }
            }
        }

        // Preload disk caches off MainActor, quiet refresh, then retry queued marks every five minutes while on.
        context.task {
            await self.loadFromDiskAsync()
            await BangumiLibraryIndex.shared.loadFromDiskAsync()
            await self.silentRefresh()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                if Task.isCancelled { break }
                await self.flushPending()
            }
        }
    }
}
