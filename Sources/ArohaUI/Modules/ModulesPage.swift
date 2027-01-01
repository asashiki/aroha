import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

func moduleHomepageURL(_ raw: String?) -> URL? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty,
          let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(),
          scheme == "https" || scheme == "http" else { return nil }
    return url
}

/// Installed modules stay local. The lists are fetched when Discover opens.
struct ModulesPage: View {
    @State private var tab = 0
    @State private var searchText = ""
    @State private var category = "全部"
    @State private var configuring: String?
    @State private var inspecting: PluginManifest?
    @State private var dropTargeted = false
    @State private var featuredID: String?

    private static let columns = [GridItem(.adaptive(minimum: 268, maximum: 380), spacing: 12, alignment: .top)]
    private var host: PluginHost { .shared }
    var catalog: PluginCatalog = .shared
    private var query: String { searchText.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func matches(_ manifest: PluginManifest) -> Bool {
        guard category == "全部" || manifest.category == category else { return false }
        return query.isEmpty || [manifest.name, manifest.summary, manifest.category, manifest.author ?? "", manifest.id]
            .contains { $0.localizedCaseInsensitiveContains(query) }
    }

    private var planned: [PluginManifest] {
        let names = Set(catalog.plugins.map(\.manifest.name) + host.entries.map(\.manifest.name))
        return host.planned.filter { !names.contains($0.name) }
    }

    // An unofficial module's category is unreviewed text, so it never becomes a chip of its own.
    private var categories: [String] {
        let source = tab == 0 ? host.entries.map(\.manifest) : catalog.plugins.map(\.manifest) + planned
        // In the order of the list, which has the best first.
        var seen: Set<String> = []
        return ["全部"] + source.map(\.category).filter { seen.insert($0).inserted }
    }

    /// The linked module when it is listed in the lower, unofficial grid.
    private var featuredCommunityID: String? {
        tab == 1 ? catalog.community.first { $0.id == featuredID }?.id : nil
    }

    private func revealCommunity(_ proxy: ScrollViewProxy) {
        guard featuredCommunityID != nil else { return }
        // The section may only just have been added; scroll once it is laid out.
        Task { @MainActor in proxy.scrollTo("modules-community", anchor: .top) }
    }

    var body: some View {
        let _ = host.settingsVersion
        ZStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header(installedCount: host.entries.count)
                        if categories.count > 2 {
                            FlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(categories, id: \.self) { c in
                                    ArohaChip(c, selected: category == c) {
                                        featuredID = nil
                                        category = c
                                    }
                                }
                            }
                        }
                        if tab == 0 { installed } else { discover }
                    }
                    .frame(maxWidth: 1120, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 18)
                    .id("modules-top")
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .background(PageBackground())
                .onChange(of: AppState.shared.pendingCatalogPluginID, initial: true) { _, id in
                    guard let id else { return }
                    AppState.shared.pendingCatalogPluginID = nil
                    configuring = nil
                    inspecting = nil
                    featuredID = id.isEmpty ? nil : id
                    searchText = ""
                    category = "全部"
                    if tab == 1 { refresh() } else { tab = 1 }
                    proxy.scrollTo("modules-top", anchor: .top)
                    revealCommunity(proxy)
                }
                .onChange(of: featuredCommunityID) { revealCommunity(proxy) }
            }

            if dropTargeted {
                RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                    .fill(Theme.accentSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.medium, style: .continuous)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.square.on.square")
                                .font(.system(size: FontSize.drop, weight: .medium))
                                .foregroundStyle(Theme.accent)
                            Text("松开以安装 .arohaplugin 插件")
                                .font(.system(size: FontSize.row, weight: .semibold))
                                .foregroundStyle(Theme.onBackground)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.outline))
                    }
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("模块")
        .tint(Theme.accent)
        .onChange(of: tab) { _, selected in
            category = "全部"
            if selected == 1 { refresh() } else { featuredID = nil }
        }
        .onChange(of: categories) { _, available in
            if !available.contains(category) { category = "全部" }
        }
        .onChange(of: searchText) { if !query.isEmpty { featuredID = nil } }
        .onChange(of: AppState.shared.refreshTick) { if tab == 1 { refresh() } }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: handleDrop)
        .sheet(item: Binding(get: { configuring.map(IdBox.init) }, set: { configuring = $0?.id })) { box in
            ModuleConfigSheet(pluginId: box.id) { configuring = nil }
        }
        .sheet(item: $inspecting) { m in
            PlannedDetailSheet(manifest: m) { inspecting = nil }
        }
    }

    @ViewBuilder private var installed: some View {
        let shown = host.entries.map(\.manifest).filter { matches($0) }
        if shown.isEmpty {
            emptyState(host.entries.isEmpty && query.isEmpty)
        } else {
            LazyVGrid(columns: Self.columns, spacing: 12) {
                ForEach(shown) { manifest in
                    ModuleCard(manifest: manifest) { configuring = manifest.id }
                }
            }
        }
    }

    private func listed(_ plugins: [CatalogPlugin]) -> [CatalogPlugin] {
        var visible = plugins.filter { matches($0.manifest) }
        if let index = visible.firstIndex(where: { $0.id == featuredID }) {
            let featured = visible.remove(at: index)
            visible.insert(featured, at: 0)
        }
        return visible
    }

    @ViewBuilder private var discover: some View {
        let official = listed(catalog.plugins)
        let community = listed(catalog.community)
        let upcoming = planned.filter { matches($0) }
        // Offline fails both feeds; one message is enough.
        let communityFailed = catalog.communityError != nil && catalog.error == nil
        if catalog.isLoading && catalog.plugins.isEmpty && catalog.community.isEmpty {
            ProgressView("正在获取插件…")
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 28)
        } else if let error = catalog.error {
            retryRow("未能刷新插件目录", detail: error)
        } else if let featuredID, !catalog.isLoading, !(official + community).contains(where: { $0.id == featuredID }) {
            retryRow("目录里没有找到这个插件", detail: featuredID)
        } else if official.isEmpty && upcoming.isEmpty && community.isEmpty && !communityFailed && !catalog.isLoading {
            emptyState(query.isEmpty && category == "全部")
        }
        if !official.isEmpty || !upcoming.isEmpty {
            LazyVGrid(columns: Self.columns, spacing: 12) {
                ForEach(official) { card($0) }
                ForEach(upcoming) { manifest in
                    PlannedCard(manifest: manifest) { inspecting = manifest }
                }
            }
        }
        if !community.isEmpty || communityFailed {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("非官方")
                    .font(.system(size: FontSize.heading, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .accessibilityAddTraits(.isHeader)
                Text("作者自行发布，Aroha 没有审核")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.tertiaryText)
            }
            .padding(.top, 6)
            .id("modules-community")
            if communityFailed {
                HStack(spacing: 10) {
                    Text("未能刷新非官方模块").font(.system(size: FontSize.body)).foregroundStyle(Theme.tertiaryText)
                    ArohaPill("重试", action: refresh).disabled(catalog.isLoading)
                }
            }
            LazyVGrid(columns: Self.columns, spacing: 12) {
                ForEach(community) { card($0) }
            }
        }
    }

    private func card(_ plugin: CatalogPlugin) -> some View {
        CatalogCard(plugin: plugin, featured: plugin.id == featuredID, catalog: catalog) {
            configuring = plugin.id
        }
    }

    private func retryRow(_ title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.secondaryText)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).foregroundStyle(Theme.onBackground)
                Text(detail).font(.callout).foregroundStyle(Theme.secondaryText).textSelection(.enabled)
            }
            Spacer()
            ArohaPill("重试", symbol: "arrow.clockwise", action: refresh)
                .disabled(catalog.isLoading)
        }
        .padding(.vertical, 10)
    }

    private func refresh() {
        Task { @MainActor in
            guard !catalog.isLoading else { return }
            await catalog.refresh()
            await catalog.updateInstalled()
        }
    }

    private func header(installedCount: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            ArohaSegments(items: ["已安装 · \(installedCount)", "发现"], selection: $tab)
                .fixedSize()
            Spacer(minLength: 8)
            if tab == 1 {
                Button(action: refresh) {
                    if catalog.isLoading {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .buttonStyle(.plain)
                .frame(width: 24)
                .disabled(catalog.isLoading)
                .help("刷新插件目录 (⌘R)")
            }
            ArohaSearchField("搜索模块…", text: $searchText, width: 196)
            Menu {
                Button {
                    installLocal()
                } label: {
                    Label("安装本地插件…", systemImage: "plus.square.on.square")
                }
                Button {
                    NSWorkspace.shared.open(ArohaPaths.plugins)
                } label: {
                    Label("打开插件文件夹", systemImage: "folder")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: FontSize.text, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
        }
    }

    private func emptyState(_ none: Bool) -> some View {
        VStack(spacing: 8) {
            Text(none ? (tab == 0 ? "还没有安装任何模块" : "暂时没有可安装的插件") : "没有找到匹配「\(searchText)」的模块")
                .font(.system(size: FontSize.text, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            if !none { ArohaPill("清除搜索") { searchText = ""; category = "全部" } }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }

    private func installLocal() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择一个 .arohaplugin 插件文件夹"
        panel.prompt = "安装"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if Self.installBundle(url) { tab = 0 }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            let stream = AsyncStream<URL> { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    if let data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        continuation.yield(url)
                    }
                    continuation.finish()
                }
            }
            Task { @MainActor in
                for await url in stream {
                    if Self.installBundle(url) { tab = 0 }
                }
            }
        }
        return true
    }

    @MainActor
    private static func installBundle(_ url: URL) -> Bool {
        guard url.pathExtension == "arohaplugin" else {
            PluginHost.shared.toast = "请选择 .arohaplugin 插件文件夹"
            return false
        }
        do {
            let m = try ScriptPlugins.install(from: url)
            PluginHost.shared.toast = "已安装「\(m.name)」"
            return true
        } catch {
            PluginHost.shared.toast = "安装失败：\(error.localizedDescription)"
            return false
        }
    }
}

private struct IdBox: Identifiable { let id: String }

struct ModuleCard: View {
    let manifest: PluginManifest
    let onConfigure: () -> Void
    @State private var hovering = false

    var body: some View {
        let host = PluginHost.shared
        let isOn = host.isEnabled(manifest.id)
        let active = host.isActive(manifest.id)
        let takedown = host.takedown(manifest.id)
        let homepage = moduleHomepageURL(manifest.homepageURL)
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: FontSize.title, weight: .medium))
                    .foregroundStyle(isOn ? Theme.onBackground : Theme.tertiaryText)
                    .frame(width: 36, height: 36)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                Text(manifest.name)
                    .font(.system(size: FontSize.heading, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let homepage {
                    Button {
                        NSWorkspace.shared.open(homepage)
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: FontSize.footnote, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 24, height: 24)
                            .background(Theme.surfaceHigh.opacity(0.7), in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开项目主页")
                }
                Toggle("", isOn: Binding(get: { isOn }, set: { host.setEnabled(manifest.id, $0) }))
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .controlSize(.mini)
                    .labelsHidden()
                    .accessibilityLabel("启用\(manifest.name)")
                    .disabled(takedown != nil)
            }
            Text(takedown?.reason ?? manifest.summary)
                .font(.system(size: FontSize.body))
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2, reservesSpace: true)
                .help(takedown?.reason ?? "")
            HStack {
                Text(takedown != nil ? "已下架" : (isOn ? (active ? "已启用" : "正在启用…") : "未启用"))
                    .font(.system(size: FontSize.footnote, weight: .medium))
                    .foregroundStyle(isOn ? Theme.secondaryText : Theme.tertiaryText)
                if host.source(manifest.id) != nil {
                    Text("非官方").font(.caption).foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
                ArohaPill("配置", action: onConfigure)
            }
        }
        .padding(14)
        .background(hovering ? Theme.surfaceHover : Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .strokeBorder(hovering ? Theme.onBackground.opacity(0.16) : Theme.outline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .onTapGesture(perform: onConfigure)
        .onHover { hovering = $0 }
        .animation(Motion.cardHover, value: hovering)
    }
}

private struct PlannedCard: View {
    let manifest: PluginManifest
    let onOpen: () -> Void

    var body: some View {
        DiscoveryCard(manifest: manifest) {
            HStack {
                Text("计划中")
                    .font(.system(size: FontSize.caption, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                Spacer()
            }
        }
        .onTapGesture(perform: onOpen)
        .accessibilityAddTraits(.isButton)
    }
}

struct DiscoveryCard<Footer: View>: View {
    let manifest: PluginManifest
    var featured = false
    @ViewBuilder let footer: () -> Footer
    @State private var hovering = false

    var body: some View {
        let homepage = moduleHomepageURL(manifest.homepageURL)
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: FontSize.title, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 36, height: 36)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
                Text(manifest.name)
                    .font(.system(size: FontSize.heading, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let homepage {
                    Button {
                        NSWorkspace.shared.open(homepage)
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: FontSize.footnote, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 24, height: 24)
                            .background(Theme.surfaceHigh.opacity(0.7), in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开项目主页")
                }
            }
            Text(manifest.summary)
                .font(.system(size: FontSize.body))
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2, reservesSpace: true)
                .help(manifest.summary)
            footer().frame(minHeight: 26)
        }
        .padding(14)
        .background(hovering ? Theme.surfaceHover : Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
            .strokeBorder(featured ? Theme.accentBorder : (hovering ? Theme.onBackground.opacity(0.16) : Theme.outline), lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .onHover { hovering = $0 }
        .animation(Motion.cardHover, value: hovering)
    }
}

struct PlannedDetailSheet: View {
    let manifest: PluginManifest
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(
                symbol: manifest.symbol,
                title: manifest.name,
                homepageURL: manifest.homepageURL,
                close: close
            )
            Text(manifest.summary)
                .font(.system(size: FontSize.control))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Theme.outline))
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 440, height: 240)
        .background(Theme.background)
        .tint(Theme.accent)
    }
}

struct SheetHeader: View {
    let symbol: String
    let title: String
    var homepageURL: String? = nil
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: FontSize.title, weight: .medium))
                .foregroundStyle(Theme.onBackground)
                .frame(width: 36, height: 36)
                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.tile, style: .continuous))
            Text(title)
                .font(.title3.weight(.semibold))
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
            Spacer()
            if let url = moduleHomepageURL(homepageURL) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: FontSize.body, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开项目主页")
            }
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.tertiaryText)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }
}
