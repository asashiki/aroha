import SwiftUI
import Observation
import ArohaCore

/// Every server's libraries (sidebar + home "查看全部"), cached for an instant sidebar,
/// with user-configured ordering (`SettingKey.libraryOrder`) and visibility (`SettingKey.hiddenLibraries`).
@MainActor @Observable
final class LibraryStore {
    static let shared = LibraryStore()

    private(set) var libraries: [String: [Library]] = [:]
    private(set) var loading: Set<String> = []
    private(set) var errors: [String: String] = [:]

    /// Hidden library IDs (`"<serverId>/<itemId>"`), persisted via `SettingKey.hiddenLibraries`.
    private(set) var hiddenIds: Set<String> = []
    /// Custom library order (`"<serverId>/<itemId>"`), persisted via `SettingKey.libraryOrder`.
    private(set) var customOrder: [String] = []

    private init() {
        hiddenIds = Set(Self.readStringList(.hiddenLibraries))
        customOrder = Self.readStringList(.libraryOrder)
    }

    init(libraries: [String: [Library]], customOrder: [String], hiddenIds: Set<String> = []) {
        self.libraries = libraries
        self.customOrder = customOrder
        self.hiddenIds = hiddenIds
    }

    func libraries(of serverId: String) -> [Library] { libraries[serverId] ?? [] }

    /// Libraries for a server (excluding Live TV), ordered by `customOrder` and optionally excluding hidden ones.
    func orderedLibraries(of serverId: String, includeHidden: Bool = false) -> [Library] {
        let base = libraries(of: serverId).filter { $0.collectionType != "livetv" }
        let orderIndex = Dictionary(customOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
        let sorted = base.enumerated().sorted { lhs, rhs in
            let li = orderIndex[lhs.element.id]
            let ri = orderIndex[rhs.element.id]
            switch (li, ri) {
            case let (a?, b?): return a < b
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return lhs.offset < rhs.offset
            }
        }.map(\.element)
        return includeHidden ? sorted : sorted.filter { !hiddenIds.contains($0.id) }
    }

    func isHidden(_ library: Library) -> Bool {
        hiddenIds.contains(library.id)
    }

    func hiddenCount(of serverId: String) -> Int {
        libraries(of: serverId).filter { $0.collectionType != "livetv" && hiddenIds.contains($0.id) }.count
    }

    func setHidden(_ library: Library, _ hidden: Bool) {
        if hidden {
            hiddenIds.insert(library.id)
            if case .library(let selected) = AppState.shared.selection, selected.id == library.id {
                AppState.shared.selection = .home
            }
        } else {
            hiddenIds.remove(library.id)
        }
        Self.writeStringList(.hiddenLibraries, Array(hiddenIds).sorted())
    }

    func toggleHidden(_ library: Library) {
        setHidden(library, !isHidden(library))
    }

    /// Moves a library up (`direction = -1`) or down (`direction = +1`) within its server's list.
    func moveLibrary(_ library: Library, in serverId: String, direction: Int, includeHidden: Bool = true) {
        var list = orderedLibraries(of: serverId, includeHidden: includeHidden)
        guard let idx = list.firstIndex(where: { $0.id == library.id }) else { return }
        let target = idx + direction
        guard list.indices.contains(target) else { return }
        list.swapAt(idx, target)
        applyServerOrder(list.map(\.id), for: serverId)
    }

    /// Moves `draggedId` to `targetId`'s position within `serverId`'s library list (drag-and-drop reorder).
    func moveLibrary(serverId: String, draggedId: String, toTargetId targetId: String, includeHidden: Bool = true) {
        guard draggedId != targetId else { return }
        var list = orderedLibraries(of: serverId, includeHidden: includeHidden)
        guard let fromIndex = list.firstIndex(where: { $0.id == draggedId }),
              let toIndex = list.firstIndex(where: { $0.id == targetId }) else { return }
        let moved = list.remove(at: fromIndex)
        list.insert(moved, at: toIndex)
        if !includeHidden {
            let allOrdered = orderedLibraries(of: serverId, includeHidden: true)
            var visibleIter = list.makeIterator()
            let merged = allOrdered.map { lib -> String in
                if hiddenIds.contains(lib.id) { return lib.id }
                return visibleIter.next()?.id ?? lib.id
            }
            applyServerOrder(merged, for: serverId)
        } else {
            applyServerOrder(list.map(\.id), for: serverId)
        }
    }

    func applyServerOrder(_ orderedIds: [String], for serverId: String) {
        let serverSet = Set(libraries(of: serverId).map(\.id))
        var next = customOrder.filter { !serverSet.contains($0) }
        next.append(contentsOf: orderedIds)
        customOrder = next
        Self.writeStringList(.libraryOrder, customOrder)
    }

    func hasCustomization(for serverId: String) -> Bool {
        let serverSet = Set(libraries(of: serverId).map(\.id))
        if !hiddenIds.isDisjoint(with: serverSet) { return true }
        return customOrder.contains { serverSet.contains($0) }
    }

    func resetCustomization(for serverId: String) {
        let serverSet = Set(libraries(of: serverId).map(\.id))
        hiddenIds.subtract(serverSet)
        customOrder.removeAll { serverSet.contains($0) }
        Self.writeStringList(.hiddenLibraries, Array(hiddenIds).sorted())
        Self.writeStringList(.libraryOrder, customOrder)
    }

    func reloadPreferences() {
        hiddenIds = Set(Self.readStringList(.hiddenLibraries))
        customOrder = Self.readStringList(.libraryOrder)
    }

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
            if let cached = await MediaCache.shared.valueAsync([Library].self, key: "\(a.id)/libraries") {
                if libraries[a.id] == nil { libraries[a.id] = cached }
            }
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

    // MARK: - Persistence helpers (compatible with both JSON string and [String] UserDefaults storage)

    static func readStringList(_ key: SettingKey) -> [String] {
        let raw = Settings.defaults.object(forKey: key.rawValue)
        if let arr = raw as? [String] { return arr }
        if let str = raw as? String, !str.isEmpty, let data = str.data(using: .utf8),
           let decoded = try? JSONDecoder().decode([String].self, from: data) {
            return decoded
        }
        return []
    }

    static func writeStringList(_ key: SettingKey, _ list: [String]) {
        guard let data = try? JSONEncoder().encode(list), let str = String(data: data, encoding: .utf8) else { return }
        Settings.set(key, str)
    }
}
