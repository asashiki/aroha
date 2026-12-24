import Foundation

/// Tells media servers what was finished or marked in Aroha, and keeps trying across launches when one is offline.
/// One row per item: the newest action replaces an older one. Each server has its own line.
public actor WatchSync {
    public static let shared = WatchSync(store: .shared) { server in
        await MainActor.run { ServerManager.shared.client(server) }
    }

    private let store: WorkStore
    private let client: @Sendable (String) async -> (any MediaServerClient)?
    private var turns: [String: Task<Bool, Never>] = [:]

    public init(store: WorkStore, client: @escaping @Sendable (String) async -> (any MediaServerClient)?) {
        self.store = store
        self.client = client
    }

    /// `server` nil: all of them. false: something is still waiting there.
    @discardableResult
    public func flush(server: String? = nil) async -> Bool {
        let servers = server.map { [$0] } ?? Set(store.pending().map(\.ref.serverId))
        let running = servers.map { turn($0) }
        var done = true
        for pass in running where await !pass.value { done = false }
        return done
    }

    /// After the pass already under way, so two never send the same row.
    private func turn(_ server: String) -> Task<Bool, Never> {
        let previous = turns[server]
        let next = Task {
            _ = await previous?.value
            return await self.pass(server)
        }
        turns[server] = next
        return next
    }

    private func pass(_ server: String) async -> Bool {
        guard !store.pending(server: server).isEmpty else { return true }
        guard let client = await self.client(server) else { return false }
        // Marks of someone who was signed in before wait until they are back.
        let user = client.account.userId
        var last = 0
        // Oldest first. An action that replaced a row meanwhile has a higher revision and still gets its turn.
        while let row = store.claim(server: server, user: user).first(where: { $0.revision > last }) {
            last = row.revision
            do {
                try await send(row, client)
                store.complete(row)
            } catch MediaServerError.http(404, _) {
                Log.info("watched", "item is gone, dropping its mark")
                store.complete(row)
            } catch {
                store.postpone(row)
                // Later rows may be about episodes of this one, or fail the same way.
                if case MediaServerError.http(let code, _) = error, code != 401, !row.isContainer { continue }
                break
            }
        }
        return store.claim(server: server, user: user).isEmpty
    }

    private func send(_ row: PendingWatch, _ client: any MediaServerClient) async throws {
        let item = try await client.item(row.ref.itemId)
        guard store.isCurrent(row), !store.isOutdated(row, item) else { return }
        // Repeating a mark would count as another play on Plex. Taking one back is always sent: a season reads as
        // unwatched as soon as one episode is.
        if row.watched, item.user.played { return }
        // Something was played there while this waited, and not by Aroha: the server knows better by now.
        if row.attempts > 0, let played = item.user.lastPlayed,
           played > max(row.date, store.lastPlay(item) ?? .distantPast).addingTimeInterval(120) { return }
        try await client.setPlayed(row.ref.itemId, row.watched)
    }
}
