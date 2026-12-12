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
        // Drop removed servers.
        let validIds = Set(accounts.map(\.id))
        for id in servers.keys where !validIds.contains(id) {
            servers[id] = nil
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

private struct HomeShelfOption: Identifiable {
    let id: String
    let title: String
}

struct HomeView: View {
    @State private var model = HomeModel()
    @State private var editingHome = false
    @State private var hoveredEdit = false
    @AppStorage(SettingKey.homeHiddenSections.rawValue) private var hiddenSectionsRaw = ""
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    private var hiddenSections: Set<String> {
        guard !hiddenSectionsRaw.isEmpty,
              let data = hiddenSectionsRaw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(list)
    }

    private func setSectionHidden(_ id: String, _ hidden: Bool) {
        var next = hiddenSections
        if hidden { next.insert(id) } else { next.remove(id) }
        if let data = try? JSONEncoder().encode(Array(next).sorted()),
           let str = String(data: data, encoding: .utf8) {
            hiddenSectionsRaw = str
        }
    }

    private func showAllSections() {
        hiddenSectionsRaw = ""
    }

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        let plugin = PluginHost.shared.homeShelves
        let accounts = ServerManager.shared.accounts
        let multi = accounts.count > 1
        let resume = model.merged(.continueWatching)
        let next = model.merged(.nextUp)
        let serverEntries = model.perServer()
        let hidden = hiddenSections

        let options = availableOptions(resume: resume, next: next, plugin: plugin, serverEntries: serverEntries, multi: multi)
        let visiblePlugins: [(id: String, view: AnyView)] = plugin.compactMap { shelf in
            guard !hidden.contains("plugin:\(shelf.id)"), let v = shelf.content() else { return nil }
            return (shelf.id, v)
        }
        let hasAnyVisibleServerContent =
            (!resume.isEmpty && !hidden.contains("continueWatching"))
            || (!next.isEmpty && !hidden.contains("nextUp"))
            || serverEntries.contains { entry in
                entry.sections.contains { !hidden.contains(serverSectionKey(entry.account.id, $0.id)) }
            }
        let hasAnyVisiblePlugin = !visiblePlugins.isEmpty

        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: dimens.sectionSpacing + 8) {
                header(options: options)
                errors
                if !model.everLoaded {
                    SkeletonShelf(shape: .wide, count: 6)
                    SkeletonShelf(shape: .poster)
                    SkeletonShelf(shape: .poster)
                } else {
                    if !resume.isEmpty, !hidden.contains("continueWatching") {
                        ShelfRow(model.titled(.continueWatching) ?? "继续观看", loading: model.anyLoading) {
                            ForEach(resume) { item in
                                ItemCard(item: item, style: .wide) { Task { await Actions.play(item) } }
                            }
                        }
                    }

                    ForEach(visiblePlugins, id: \.id) { entry in
                        entry.view
                    }

                    if !next.isEmpty, !hidden.contains("nextUp") {
                        ShelfRow(model.titled(.nextUp) ?? "下一集") {
                            ForEach(next) { item in
                                ItemCard(item: item, style: .wide) { Task { await Actions.play(item) } }
                            }
                        }
                    }

                    ForEach(serverEntries, id: \.account.id) { entry in
                        ForEach(entry.sections) { section in
                            if !hidden.contains(serverSectionKey(entry.account.id, section.id)) {
                                shelf(section, server: multi ? entry.account.effectiveName : nil)
                            }
                        }
                    }

                    if !hasAnyVisibleServerContent && !hasAnyVisiblePlugin && !model.anyLoading {
                        if !options.isEmpty && !hidden.isEmpty {
                            VStack(spacing: 12) {
                                EmptyStateView(symbol: "slider.horizontal.3", title: "已隐藏全部首页栏目")
                                    .frame(height: 180)
                                ArohaPill("恢复全部栏目") { showAllSections() }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 32)
                        } else {
                            EmptyStateView(symbol: "sparkles.tv", title: "这里还没有内容", detail: "按 ⌘R 刷新")
                                .frame(height: 320)
                        }
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.automatic)
        .background(Theme.background)
        .task(id: "\(app.refreshTick)#\(accounts.map(\.id).joined(separator: ","))") {
            await model.load(force: app.refreshTick > 0)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.playbackDidStop"))) { _ in
            Task { await model.load(force: true) }
        }
    }

    private func header(options: [HomeShelfOption]) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("首页")
                .font(.title.weight(.bold))
                .foregroundStyle(Theme.onBackground)
            if model.anyLoading && model.everLoaded {
                ProgressView().controlSize(.small)
            }
            Spacer(minLength: 12)
            if !options.isEmpty {
                Button {
                    editingHome.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("编辑首页")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(hoveredEdit || editingHome ? Theme.onBackground : Theme.secondaryText)
                    .padding(.horizontal, 10)
                    .frame(height: 27)
                    .background(
                        (hoveredEdit || editingHome) ? Theme.surfaceHover : Theme.surface.opacity(0.65),
                        in: Capsule()
                    )
                    .overlay(Capsule().strokeBorder(Theme.outline, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { hoveredEdit = $0 }
                .popover(isPresented: $editingHome, arrowEdge: .bottom) {
                    editPopover(options: options)
                }
            }
        }
        .padding(.horizontal, dimens.screenPadding)
    }

    private func editPopover(options: [HomeShelfOption]) -> some View {
        let hidden = hiddenSections
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("首页栏目")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
                if !hidden.isEmpty {
                    Button("全部显示") { showAllSections() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            Rectangle().fill(Theme.divider).frame(height: 1)

            ScrollView(.vertical) {
                VStack(spacing: 2) {
                    ForEach(options) { opt in
                        let visible = !hidden.contains(opt.id)
                        HStack(spacing: 10) {
                            Text(opt.title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(visible ? Theme.onBackground : Theme.tertiaryText)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { visible },
                                set: { setSectionHidden(opt.id, !$0) }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .tint(Theme.accent)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 32)
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 300)
        }
        .frame(width: 276)
        .background(Theme.surface)
    }

    private func availableOptions(
        resume: [MediaItem],
        next: [MediaItem],
        plugin: [HomeShelf],
        serverEntries: [(account: ServerAccount, sections: [HomeSection])],
        multi: Bool
    ) -> [HomeShelfOption] {
        var result: [HomeShelfOption] = []
        if !resume.isEmpty {
            result.append(HomeShelfOption(id: "continueWatching", title: model.titled(.continueWatching) ?? "继续观看"))
        }
        for shelf in plugin {
            let name = PluginHost.shared.manifest(shelf.pluginId)?.name ?? shelf.id
            result.append(HomeShelfOption(id: "plugin:\(shelf.id)", title: name))
        }
        if !next.isEmpty {
            result.append(HomeShelfOption(id: "nextUp", title: model.titled(.nextUp) ?? "下一集"))
        }
        for entry in serverEntries {
            for section in entry.sections {
                let title = multi ? "\(section.title) · \(entry.account.effectiveName)" : section.title
                result.append(HomeShelfOption(id: serverSectionKey(entry.account.id, section.id), title: title))
            }
        }
        return result
    }

    private func serverSectionKey(_ serverId: String, _ sectionId: String) -> String {
        "server:\(serverId):\(sectionId)"
    }

    @ViewBuilder private var errors: some View {
        let failed = ServerManager.shared.accounts.filter { model.servers[$0.id]?.error != nil }
        ForEach(failed) { a in
            ErrorBanner("\(a.effectiveName)：\(model.servers[a.id]?.error ?? "")") {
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
