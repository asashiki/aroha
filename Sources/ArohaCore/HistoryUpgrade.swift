import Foundation

/// Brings what earlier versions recorded up to date: finds the library items behind old history rows, attaches their
/// works, and turns finished sessions into watched marks. Safe to run at every launch; without anything new it does
/// nothing. Only reads from the servers.
public enum HistoryUpgrade {
    /// Rows whose item is gone for good would otherwise cost a full library listing at every launch.
    private static let retryAfter: TimeInterval = 7 * 86400

    public static func run(clients: [any MediaServerClient], history: ViewingHistory = .shared, store: WorkStore = .shared) async {
        // Keys of the oldest versions name no server. With one account there is only one they can mean.
        if clients.count == 1, let only = clients.first,
           await MainActor.run(body: { ServerManager.shared.accounts.count == 1 }),
           let data = try? Data(contentsOf: ArohaPaths.appSupport.appendingPathComponent("bangumi_map.json")),
           let map = try? JSONDecoder().decode([String: Int].self, from: data) {
            store.importLegacy(map, server: only.account.id)
        }
        await run(clients: clients, history: history, store: store, now: Date())
    }

    /// Touches nothing but its arguments, so tests can call it.
    static func run(clients: [any MediaServerClient], history: ViewingHistory, store: WorkStore, now: Date) async {
        do {
            try await fill(clients, history, store, now)
        } catch {
            // Every row is still as it was; the next launch tries again.
            Log.error("viewing", "old history could not be matched to the library: \(error)")
        }
        guard !Task.isCancelled else { return }
        do { store.importFinished(try await history.finished().map { (media: $0.media, date: $0.date, watched: true) }) }
        catch { Log.error("viewing", "finished sessions could not be read: \(error)") }
    }

    private static func fill(_ clients: [any MediaServerClient], _ history: ViewingHistory, _ store: WorkStore, _ now: Date) async throws {
        let open = try await history.unidentified()
        var wanted = Set(open)
        guard !wanted.isEmpty else { return }
        var found: [String: ViewingMedia] = [:]       // by the old item digest
        var foundSeries: [String: ViewingMedia] = [:] // by the old series digest, when the episode itself is gone
        var known: [MediaItem] = []
        var finished: [(media: ViewingMedia, date: Date, watched: Bool)] = []
        var left = Set<String>()     // rows that wait for a complete look
        var together = Set<String>() // rows that may only be filled once their marks are saved
        var verdicts: [String: String] = [:], progress: [String: String] = [:]
        for client in clients {
            guard !wanted.isEmpty, !Task.isCancelled else { break }
            let account = "\(client.account.id).\(client.account.userId)"
            // What a full look did not find is gone, or a file. New rows without an identity come from an earlier version
            // that was used again since.
            let tried = "history.tried.\(account)"
            if let last = store.note(tried).flatMap(Double.init).map(Date.init(timeIntervalSince1970:)),
               abs(now.timeIntervalSince(last)) < retryAfter, !wanted.contains(where: { $0.isFromLibrary && $0.seen > last }) { continue }
            let library = await scan(client, for: wanted)
            found.merge(library.items) { first, _ in first }
            foundSeries.merge(library.series) { first, _ in first }
            known += library.known
            wanted = wanted.filter { found[$0.id] == nil && ($0.seriesID.map { foundSeries[$0] == nil } ?? true) }
            // What could not be read may still hold the rest: ask this server again next time.
            if library.isComplete { progress[tried] = String(now.timeIntervalSince1970) }

            // Earlier versions sent 「标记为未看」 to the server only. Where it has no trace of a play, the old sessions were
            // taken back, as long as that is the exception. When it holds for most of what was finished there, the server
            // has lost its history, and its silence says nothing. Only a complete look can tell, counting what earlier
            // looks have filled; the answer is kept, because later runs see only a few new rows.
            let verdict = "history.kept.\(account)", tally = "history.traced.\(account)"
            let sessions = library.finished(open)
            let ids = Set(sessions.map(\.media.id)), silent = ids.subtracting(library.played)
            let traced = ids.count - silent.count + (store.note(tally).flatMap(Int.init) ?? 0)
            var keepsHistory = store.note(verdict).map { $0 == "yes" }
            if keepsHistory == nil, library.isComplete, silent.count + traced > 1 {
                keepsHistory = silent.count <= traced
                verdicts[verdict] = silent.count <= traced ? "yes" : "no"
            }
            let waits = keepsHistory == nil && !library.isComplete
            if waits {
                left.formUnion(silent)
                progress[tally] = String(traced)
            }
            for session in sessions {
                let isSilent = silent.contains(session.media.id)
                if isSilent && waits { continue }
                finished.append((media: session.media, date: session.date, watched: !isSilent || keepsHistory != true))
            }
            if waits || (keepsHistory == true && !silent.isEmpty) { together.formUnion(ids) }
        }
        guard !Task.isCancelled else { return }
        var isSaved = store.isPersistent
        for (note, value) in verdicts { store.setNote(note, value) }
        if !known.isEmpty {
            // Said first: once the rows have an identity, this is the only trace of what was taken back. The import of all
            // finished sessions then finds a decision of the same date and leaves it.
            store.importFinished(finished)
            // Marks that are not on disk must be found again, and judged again among the same episodes.
            isSaved = isSaved && store.isPersistent
            if !isSaved { left.formUnion(together) }
            try await history.identify(items: found, series: foundSeries, leaving: left)
            store.ensure(known)
        }
        guard isSaved || together.isEmpty else { return }
        for (note, value) in progress { store.setNote(note, value) }
    }

    private struct Library {
        var items: [String: ViewingMedia] = [:]
        /// Only shows whose episodes were read: a missing answer must not pass for a missing episode.
        var series: [String: ViewingMedia] = [:]
        var known: [MediaItem] = []
        /// Of `items`, those the server has any trace of a play for.
        var played = Set<String>()
        var isComplete = true

        mutating func add(_ item: MediaItem, as media: ViewingMedia) {
            items[media.id] = media
            known.append(item)
            if item.user.played || item.user.position > 0 || item.user.playCount > 0 { played.insert(media.id) }
        }

        func finished(_ open: [ViewingHistory.Unidentified]) -> [(media: ViewingMedia, date: Date)] {
            open.compactMap { row in
                guard let date = row.finished, let media = items[row.id] else { return nil }
                return (media: media, date: date)
            }
        }
    }

    /// One unreadable list or show costs only itself.
    private static func scan(_ client: any MediaServerClient, for wanted: Set<ViewingHistory.Unidentified>) async -> Library {
        let user = client.account.userId
        let ids = Set(wanted.map(\.id))
        var shows = Set(wanted.compactMap(\.seriesID)), singles = Set(wanted.filter { $0.seriesID == nil }.map(\.id))
        var out = Library()
        guard let libraries = try? await client.libraries() else {
            out.isComplete = false
            return out
        }
        for library in libraries {
            let kinds: [ItemKind] = switch library.collectionType {
            case "music", "livetv", "playlists", "boxsets", "books", "photos": []
            case "movies": [.movie]
            case "tvshows": [.series]
            case "musicvideos": [.musicVideo]
            default: [.series, .movie, .video]
            }
            for kind in kinds {
                var start = 0
                while !(kind == .series ? shows : singles).isEmpty {
                    guard !Task.isCancelled, let page = try? await client.items(
                        ItemQuery(parentId: library.itemId, kinds: [kind], start: start, limit: 500)) else {
                        out.isComplete = false
                        break
                    }
                    for item in page.items {
                        let media = ViewingMedia.library(item, userID: user)
                        if item.kind != .series {
                            if singles.remove(media.id) != nil { out.add(item, as: media) }
                            continue
                        }
                        // A series' own digest is what its episodes carried.
                        guard shows.remove(media.id) != nil else { continue }
                        guard let episodes = try? await client.episodes(seriesId: item.ref.itemId, seasonId: nil) else {
                            out.isComplete = false
                            continue
                        }
                        for var episode in episodes {
                            if episode.seriesProviderIds == nil { episode.seriesProviderIds = item.providerIds }
                            let one = ViewingMedia.library(episode, userID: user)
                            if ids.contains(one.id) { out.add(episode, as: one) }
                        }
                        out.series[media.id] = media
                        out.known.append(item)
                    }
                    start += page.items.count
                    if page.items.isEmpty || start >= page.total { break }
                }
            }
        }
        return out
    }
}
