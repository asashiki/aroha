import SwiftUI
import Observation
import ArohaCore

/// Every server's libraries (sidebar + home "查看全部"), cached for an instant sidebar.
@MainActor @Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var libraries: [String: [Library]] = [:]
    private(set) var loading: Set<String> = []
    private(set) var errors: [String: String] = [:]

    private init() {}

    func libraries(of serverId: String) -> [Library] { libraries[serverId] ?? [] }

    func library(id: String?) -> Library? {
        guard let id else { return nil }
        for list in libraries.values { if let l = list.first(where: { $0.itemId == id || $0.id == id }) { return l } }
        return nil
    }

    var all: [Library] { ServerManager.shared.accounts.flatMap { libraries[$0.id] ?? [] } }

    func hasLiveTV(_ serverId: String) -> Bool {
        libraries(of: serverId).contains { $0.collectionType == "livetv" }
    }

    func load(force: Bool = false) async {
        let accounts = ServerManager.shared.accounts
        for a in accounts where libraries[a.id] == nil {
            if let cached = MediaCache.shared.value([Library].self, key: "\(a.id)/libraries") { libraries[a.id] = cached }
        }
        // Drop removed servers.
        for id in libraries.keys where !accounts.contains(where: { $0.id == id }) { libraries[id] = nil }
        await withTaskGroup(of: Void.self) { group in
            for a in accounts {
                guard force || !loading.contains(a.id) else { continue }
                group.addTask { await self.fetch(a.id) }
            }
        }
    }

    private func fetch(_ serverId: String) async {
        guard let client = ServerManager.shared.client(serverId) else { return }
        loading.insert(serverId)
        defer { loading.remove(serverId) }
        do {
            let list = try await client.libraries()
            libraries[serverId] = list
            errors[serverId] = nil
            ServerManager.shared.unreachable.remove(serverId)
            MediaCache.shared.store(list, key: "\(serverId)/libraries")
        } catch {
            errors[serverId] = error.localizedDescription
            ServerManager.shared.unreachable.insert(serverId)
        }
    }

    static func symbol(for library: Library) -> String {
        let t = library.name
        switch library.collectionType {
        case "music": return "music.note"
        case "livetv": return "antenna.radiowaves.left.and.right"
        case "playlists": return "music.note.list"
        case "boxsets": return "square.stack"
        case "photos": return "photo"
        case "books": return "book"
        default: break
        }
        if t.contains("番") || t.contains("漫") || t.contains("动画") { return t.contains("电影") ? "film.stack" : "sparkles.tv" }
        if t.contains("纪录") { return "globe.asia.australia" }
        if t.contains("综艺") { return "music.mic" }
        if t.contains("短剧") { return "iphone" }
        switch library.collectionType {
        case "movies": return "film"
        case "tvshows": return "tv"
        case "homevideos": return "video"
        case "musicvideos": return "music.note.tv"
        default: break
        }
        if t.contains("电影") { return "film" }
        if t.contains("剧") { return "tv" }
        return "folder"
    }
}
