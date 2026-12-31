import SwiftUI
import Observation
import ArohaCore
import ArohaPages
import ArohaDesign
import ArohaPluginSDK

extension HomeModel {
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
