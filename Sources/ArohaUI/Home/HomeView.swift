import SwiftUI
import Observation
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

/// Persistent Home state across sidebar switches:
/// - Cached sections render immediately (<16ms, zero skeleton/spinner) when returning to 首页.
/// - Disk cache hydration runs off `@MainActor` via `MediaCache.shared.valueAsync`.
/// - Observes `aroha.playbackDidStop` globally so Continue Watching stays fresh even when playback stops from Detail.
@MainActor @Observable
final class HomeModel {
    static let shared = HomeModel()

    struct ServerHome {
        var sections: [HomeSection] = []
        var loaded = false
        var loading = false
        var error: String?
    }
    private(set) var servers: [String: ServerHome] = [:]
    /// True only during an explicit user-triggered refresh (`⌘R`) or initial load with no cached data.
    private(set) var showingRefreshIndicator = false

    @ObservationIgnored private var lastFetchedAt: Date?
    @ObservationIgnored private var lastHandledRefreshTick = 0
    @ObservationIgnored private var activeFetchTask: Task<Void, Never>?
    @ObservationIgnored private var stopObserver: NSObjectProtocol?
    @ObservationIgnored private var fetchGeneration = 0
    @ObservationIgnored private var retrying: Set<String> = []

    private static let staleInterval: TimeInterval = 30

    private init() {
        stopObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("aroha.playbackDidStop"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.triggerLoad(force: true, silent: true)
            }
        }
    }

    func triggerLoad(force: Bool, silent: Bool = false) {
        activeFetchTask?.cancel()
        activeFetchTask = Task { [weak self] in
            await self?.load(force: force, silent: silent)
        }
    }

    func loadIfNeeded(refreshTick: Int) async {
        let force = refreshTick != lastHandledRefreshTick
        lastHandledRefreshTick = refreshTick
        await load(force: force, silent: everLoaded && !force)
    }

    func load(force: Bool, silent: Bool = false) async {
        // A view's initial load can still be in flight when playback reports a stop.
        // Its older snapshots must not overwrite the forced refresh or the disk cache.
        if force { fetchGeneration &+= 1 }
        let generation = fetchGeneration
        let accounts = ServerManager.shared.accounts
        let validIds = Set(accounts.map(\.id))

        // Drop removed servers.
        for id in servers.keys where !validIds.contains(id) {
            servers[id] = nil
        }

        // Hydrate any uncached servers asynchronously off @MainActor.
        let unhydrated = accounts.filter { servers[$0.id] == nil }
        if !unhydrated.isEmpty {
            await withTaskGroup(of: (String, [HomeSection]?).self) { group in
                for a in unhydrated {
                    let id = a.id
                    group.addTask {
                        let cached = await MediaCache.shared.valueAsync([HomeSection].self, key: "\(id)/home")
                        return (id, cached)
                    }
                }
                for await (id, cached) in group {
                    guard generation == fetchGeneration, servers[id] == nil else { continue }
                    var home = ServerHome()
                    if let cached {
                        home.sections = cached
                        home.loaded = true
                    }
                    servers[id] = home
                }
            }
        }

        guard !Task.isCancelled, generation == fetchGeneration else { return }

        // If we already have fresh data and this isn't a forced refresh, return immediately with zero flicker.
        let hasUnloadedServer = accounts.contains { servers[$0.id]?.loaded != true }
        if !force, !hasUnloadedServer, let last = lastFetchedAt, Date().timeIntervalSince(last) < Self.staleInterval {
            return
        }

        let shouldIndicate = !silent && (force || !everLoaded)
        if shouldIndicate { showingRefreshIndicator = true }
        defer { if shouldIndicate { showingRefreshIndicator = false } }

        await withTaskGroup(of: Void.self) { group in
            for a in accounts {
                let id = a.id
                let isSilent = silent || servers[id]?.loaded == true
                group.addTask { await self.fetch(id, silent: isSilent, generation: generation) }
            }
        }
        if !Task.isCancelled, generation == fetchGeneration {
            lastFetchedAt = Date()
        }
    }

    /// Retries only the failed servers. Keeps the current generation so in-flight results from the others still land.
    /// A server already being retried is left out: an older attempt timing out late would overwrite a newer success.
    func reconnect() async {
        let failed = ServerManager.shared.accounts.map(\.id).filter { servers[$0]?.error != nil && !retrying.contains($0) }
        guard !failed.isEmpty else { return }
        retrying.formUnion(failed)
        let generation = fetchGeneration
        showingRefreshIndicator = true
        await withTaskGroup(of: String.self) { group in
            for id in failed {
                group.addTask {
                    await self.fetch(id, silent: true, generation: generation)
                    return id
                }
            }
            for await id in group { retrying.remove(id) }
        }
        if retrying.isEmpty { showingRefreshIndicator = false }
    }

    private func fetch(_ id: String, silent: Bool, generation: Int) async {
        guard generation == fetchGeneration else { return }
        guard let client = ServerManager.shared.client(id) else {
            servers[id, default: .init()].error = "未登录"
            servers[id, default: .init()].loaded = true
            return
        }
        if !silent {
            servers[id, default: .init()].loading = true
        }
        do {
            let sections = try await client.homeSections()
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            servers[id, default: .init()].sections = sections
            servers[id, default: .init()].error = nil
            MediaCache.shared.store(sections, key: "\(id)/home")
            ServerManager.shared.unreachable.remove(id)
        } catch is CancellationError {
        } catch {
            guard !Task.isCancelled, generation == fetchGeneration else { return }
            servers[id, default: .init()].error = error.localizedDescription
            ServerManager.shared.unreachable.insert(id)
        }
        guard generation == fetchGeneration else { return }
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

    func availableOptions() -> [HomeShelfOption] {
        let accounts = ServerManager.shared.accounts
        let multi = accounts.count > 1
        let resume = merged(.continueWatching)
        let next = merged(.nextUp)
        let plugin = PluginHost.shared.homeShelves
        let serverEntries = perServer()

        var result: [HomeShelfOption] = []
        if !resume.isEmpty {
            result.append(HomeShelfOption(id: "continueWatching", title: titled(.continueWatching) ?? "继续观看"))
        }
        for shelf in plugin {
            let name = shelf.title ?? PluginHost.shared.manifest(shelf.pluginId)?.name ?? shelf.id
            result.append(HomeShelfOption(id: "plugin:\(shelf.id)", title: name))
        }
        if !next.isEmpty {
            result.append(HomeShelfOption(id: "nextUp", title: titled(.nextUp) ?? "下一集"))
        }
        for entry in serverEntries {
            for section in entry.sections {
                let title = multi ? "\(section.title) · \(entry.account.effectiveName)" : section.title
                result.append(HomeShelfOption(id: Self.serverSectionKey(entry.account.id, section.id), title: title))
            }
        }
        return result
    }

    static func serverSectionKey(_ serverId: String, _ sectionId: String) -> String {
        "server:\(serverId):\(sectionId)"
    }

    static func decodeHidden(_ raw: String) -> Set<String> {
        guard !raw.isEmpty,
              let data = raw.data(using: .utf8),
              let list = try? JSONDecoder().decode([String].self, from: data)
        else { return [] }
        return Set(list)
    }

    static func encodeHidden(_ set: Set<String>) -> String {
        guard !set.isEmpty,
              let data = try? JSONEncoder().encode(Array(set).sorted()),
              let str = String(data: data, encoding: .utf8)
        else { return "" }
        return str
    }
}

struct HomeShelfOption: Identifiable {
    let id: String
    let title: String
}

/// Top-bar trailing control for customizing visible Home shelves (lives in RootView's 44pt OpenAlice-style bar).
struct HomeEditButton: View {
    @State private var editingHome = false
    @State private var hoveredEdit = false
    @AppStorage(SettingKey.homeHiddenSections.rawValue) private var hiddenSectionsRaw = ""

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        let options = HomeModel.shared.availableOptions()
        if !options.isEmpty {
            Button {
                editingHome.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: FontSize.footnote, weight: .medium))
                    Text("编辑首页")
                        .font(.system(size: FontSize.body, weight: .medium))
                }
                .foregroundStyle(hoveredEdit || editingHome ? Theme.onBackground : Theme.tertiaryText)
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(
                    (hoveredEdit || editingHome) ? Theme.surfaceHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { hoveredEdit = $0 }
            .popover(isPresented: $editingHome, arrowEdge: .bottom) {
                editPopover(options: options)
            }
        }
    }

    private func editPopover(options: [HomeShelfOption]) -> some View {
        let hidden = HomeModel.decodeHidden(hiddenSectionsRaw)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("首页栏目")
                    .font(.system(size: FontSize.text, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
                if !hidden.isEmpty {
                    Button("全部显示") { hiddenSectionsRaw = "" }
                        .buttonStyle(.plain)
                        .font(.system(size: FontSize.footnote, weight: .medium))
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
                                .font(.system(size: FontSize.control, weight: .medium))
                                .foregroundStyle(visible ? Theme.onBackground : Theme.tertiaryText)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Toggle("", isOn: Binding(
                                get: { visible },
                                set: { isOn in
                                    var next = hidden
                                    if isOn { next.remove(opt.id) } else { next.insert(opt.id) }
                                    hiddenSectionsRaw = HomeModel.encodeHidden(next)
                                }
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
}

struct HomeView: View {
    private var model: HomeModel { HomeModel.shared }
    @State private var hiddenSections: Set<String> = []
    @AppStorage(SettingKey.homeHiddenSections.rawValue) private var hiddenSectionsRaw = ""
    @Environment(\.dimens) private var dimens
    private var app: AppState { AppState.shared }

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        let plugin = PluginHost.shared.homeShelves
        let accounts = ServerManager.shared.accounts
        let multi = accounts.count > 1
        let resume = model.merged(.continueWatching)
        let next = model.merged(.nextUp)
        let serverEntries = model.perServer()
        let hidden = hiddenSections

        let visiblePlugins: [(id: String, view: AnyView)] = plugin.compactMap { shelf in
            guard !hidden.contains("plugin:\(shelf.id)"), let v = shelf.content() else { return nil }
            return (shelf.id, v)
        }
        let hasAnyVisibleServerContent =
            (!resume.isEmpty && !hidden.contains("continueWatching"))
            || (!next.isEmpty && !hidden.contains("nextUp"))
            || serverEntries.contains { entry in
                entry.sections.contains { !hidden.contains(HomeModel.serverSectionKey(entry.account.id, $0.id)) }
            }
        let hasAnyVisiblePlugin = !visiblePlugins.isEmpty

        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: dimens.sectionSpacing + 8) {
                errors
                if !model.everLoaded {
                    SkeletonShelf(shape: .wide, count: 6)
                    SkeletonShelf(shape: .poster)
                    SkeletonShelf(shape: .poster)
                } else {
                    if !resume.isEmpty, !hidden.contains("continueWatching") {
                        ShelfRow(model.titled(.continueWatching) ?? "继续观看", loading: model.showingRefreshIndicator) {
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
                            if !hidden.contains(HomeModel.serverSectionKey(entry.account.id, section.id)) {
                                shelf(section, server: multi ? entry.account.effectiveName : nil)
                            }
                        }
                    }

                    if !hasAnyVisibleServerContent && !hasAnyVisiblePlugin && !model.anyLoading {
                        if !hidden.isEmpty && !model.availableOptions().isEmpty {
                            VStack(spacing: 12) {
                                EmptyStateView(symbol: "slider.horizontal.3", title: "已隐藏全部首页栏目")
                                    .frame(height: 180)
                                ArohaPill("恢复全部栏目") {
                                    hiddenSections = []
                                    hiddenSectionsRaw = ""
                                }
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
            .padding(.top, 18)
            .padding(.bottom, 36)
        }
        .scrollIndicators(.automatic)
        .background(PageBackground())
        .onAppear {
            hiddenSections = HomeModel.decodeHidden(hiddenSectionsRaw)
        }
        .onChange(of: hiddenSectionsRaw) { _, raw in
            hiddenSections = HomeModel.decodeHidden(raw)
        }
        .task(id: "\(app.refreshTick)#\(accounts.map(\.id).joined(separator: ","))") {
            await model.loadIfNeeded(refreshTick: app.refreshTick)
        }
    }

    /// One banner however many servers fail, so their retries don't pile up.
    @ViewBuilder private var errors: some View {
        let accounts = ServerManager.shared.accounts
        let failed = accounts.compactMap { a in model.servers[a.id]?.error.map { (name: a.effectiveName, reason: $0) } }
        if !failed.isEmpty {
            ErrorBanner(Self.failureMessage(failed, configured: accounts.count), lineLimit: accounts.count > 1 ? nil : 2) {
                Task { await model.reconnect() }
            }
            .padding(.horizontal, dimens.screenPadding)
        }
    }

    /// Servers sharing a reason share a line; names are dropped only when they would list every server.
    private static func failureMessage(_ failed: [(name: String, reason: String)], configured: Int) -> String {
        var groups: [(reason: String, names: [String])] = []
        for f in failed {
            if let i = groups.firstIndex(where: { $0.reason == f.reason }) {
                groups[i].names.append(f.name)
            } else {
                groups.append((f.reason, [f.name]))
            }
        }
        if configured > 1, failed.count == configured, groups.count == 1 { return "所有服务器：\(groups[0].reason)" }
        return groups.map { "\($0.names.joined(separator: "、"))：\($0.reason)" }.joined(separator: "\n")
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
