import SwiftUI
import Observation
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

/// Home of every server: cached sections at once, then the server's fresh ones (stale-while-revalidate).
@MainActor @Observable
final class HomeModel {
    struct ServerHome {
        var sections: [HomeSection] = []
        var loaded = false
        var loading = false
        var error: String?
    }
    private(set) var servers: [String: ServerHome] = [:]

    func load(force: Bool) async {
        let accounts = ServerManager.shared.accounts
        for a in accounts where servers[a.id] == nil {
            var home = ServerHome()
            if let cached = MediaCache.shared.value([HomeSection].self, key: "\(a.id)/home") {
                home.sections = cached
                home.loaded = true
            }
            servers[a.id] = home
        }
        await withTaskGroup(of: Void.self) { group in
            for a in accounts {
                group.addTask { await self.fetch(a.id) }
            }
        }
    }

    private func fetch(_ id: String) async {
        guard let client = ServerManager.shared.client(id) else {
            servers[id, default: .init()].error = "未登录"
            return
        }
        servers[id, default: .init()].loading = true
        do {
            let sections = try await client.homeSections()
            servers[id, default: .init()].sections = sections
            servers[id, default: .init()].error = nil
            MediaCache.shared.store(sections, key: "\(id)/home")
            ServerManager.shared.unreachable.remove(id)
        } catch is CancellationError {
        } catch {
            servers[id, default: .init()].error = error.localizedDescription
            ServerManager.shared.unreachable.insert(id)
        }
        servers[id, default: .init()].loading = false
        servers[id, default: .init()].loaded = true
    }

    var anyLoading: Bool { servers.values.contains { $0.loading } }
    var everLoaded: Bool { servers.values.contains { $0.loaded } }

    /// Continue watching across servers, newest first.
    func merged(_ kind: HomeSection.Kind) -> [MediaItem] {
        let lists = ServerManager.shared.accounts.compactMap { servers[$0.id]?.sections.filter { $0.kind == kind }.flatMap(\.items) }
        let all = lists.flatMap { $0 }
        guard lists.count > 1 else { return all }
        return all.sorted { ($0.user.lastPlayed ?? .distantPast) > ($1.user.lastPlayed ?? .distantPast) }
    }

    func titled(_ kind: HomeSection.Kind) -> String? {
        for a in ServerManager.shared.accounts {
            if let s = servers[a.id]?.sections.first(where: { $0.kind == kind }) { return s.title }
        }
        return nil
    }

    /// The other sections (latest per library, server custom ones), in server order.
    func perServer() -> [(account: ServerAccount, sections: [HomeSection])] {
        ServerManager.shared.accounts.map { a in
            (a, (servers[a.id]?.sections ?? []).filter { $0.kind != .continueWatching && $0.kind != .nextUp && !$0.items.isEmpty })
        }
    }
}

struct HomeView: View {
    @State private var model = HomeModel()
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    var body: some View {
        let plugin = PluginHost.shared.homeShelves
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: dimens.sectionSpacing + 6) {
                errors
                if !model.everLoaded {
                    SkeletonShelf(shape: .wide, count: 6)
                    SkeletonShelf(shape: .poster)
                    SkeletonShelf(shape: .poster)
                } else {
                    let resume = model.merged(.continueWatching)
                    if !resume.isEmpty {
                        ShelfRow(model.titled(.continueWatching) ?? "继续观看", loading: model.anyLoading) {
                            ForEach(resume) { item in
                                ItemCard(item: item, style: .wide) { Task { await Actions.play(item) } }
                            }
                        }
                    }
                    ForEach(plugin) { shelf in
                        if let v = shelf.content() { v }
                    }
                    let next = model.merged(.nextUp)
                    if !next.isEmpty {
                        ShelfRow(model.titled(.nextUp) ?? "下一集") {
                            ForEach(next) { item in
                                ItemCard(item: item, style: .wide) { Task { await Actions.play(item) } }
                            }
                        }
                    }
                    let multi = ServerManager.shared.accounts.count > 1
                    ForEach(model.perServer(), id: \.account.id) { entry in
                        ForEach(entry.sections) { section in
                            shelf(section, server: multi ? entry.account.name : nil)
                        }
                    }
                    if resume.isEmpty && next.isEmpty && model.perServer().allSatisfy({ $0.sections.isEmpty }) && !model.anyLoading {
                        EmptyStateView(symbol: "sparkles.tv", title: "这里还没有内容", detail: "服务器没有返回首页内容。按 ⌘R 刷新。")
                            .frame(height: 320)
                    }
                }
            }
            .padding(.top, 12)
            .padding(.bottom, 32)
        }
        .scrollIndicators(.automatic)
        .background(Theme.background)
        .task(id: app.refreshTick) { await model.load(force: app.refreshTick > 0) }
    }

    @ViewBuilder private var errors: some View {
        let failed = ServerManager.shared.accounts.filter { model.servers[$0.id]?.error != nil }
        ForEach(failed) { a in
            ErrorBanner("\(a.name)：\(model.servers[a.id]?.error ?? "")") {
                Task { await model.load(force: true) }
            }
            .padding(.horizontal, dimens.screenPadding)
        }
    }

    @ViewBuilder private func shelf(_ section: HomeSection, server: String?) -> some View {
        let title = server.map { "\(section.title) · \($0)" } ?? section.title
        let library = LibraryStore.shared.library(id: section.libraryId)
        ShelfRow(title) {
            if let library {
                HeadingButton { app.push(.library(library)) }
            } else if section.kind == .latest || section.kind == .custom {
                HeadingButton { app.push(.section(section)) }
            }
        } content: {
            ForEach(section.items) { ItemCard(item: $0) }
        }
    }
}
