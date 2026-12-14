import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

/// Restrained, opaque macOS sidebar:
/// - Opaque `Theme.sidebar` surface (zero translucent vibrancy bleeding)
/// - Top search entry with `⌘K` hint
/// - Primary navigation (首页, plugin pages, 模块)
/// - Collapsible per-server library sections with ordering & hiding
/// - Honest two-button utility footer (服务器 popover + 设置)
struct SidebarView: View {
    @Bindable var app: AppState

    private enum FocusField: Hashable { case list, search }
    @FocusState private var focus: FocusField?

    @State private var collapsed: Set<String> = Self.loadCollapsed()
    @State private var hoveredItem: SidebarItem?
    @State private var hoveredHeader: String?
    @State private var managingServerId: String?
    @State private var showServersPopover = false
    @State private var hoveredFooterButton: String?

    @Environment(\.openSettings) private var openSettings

    private static let collapsedDefaultsKey = "sidebar.collapsedServers"

    var body: some View {
        let store = LibraryStore.shared
        let accounts = ServerManager.shared.accounts
        let pluginPages = PluginHost.shared.sidebarPages

        VStack(spacing: 0) {
            topDragStrip
            brandRow
            searchField
                .padding(.horizontal, 12)
                .padding(.bottom, 10)

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 2) {
                    // Primary navigation
                    navRow("首页", symbol: "house", item: .home)
                    ForEach(pluginPages) { page in
                        navRow(page.title, symbol: page.symbol, item: .plugin(page.id))
                    }
                    navRow("模块", symbol: "puzzlepiece.extension", item: .modules)

                    // Multi-server library sections
                    ForEach(accounts) { account in
                        serverSection(account: account, accountsCount: accounts.count, store: store)
                            .padding(.top, 14)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focus, equals: .list)
            .onKeyPress(.upArrow) {
                moveSelection(by: -1)
                return .handled
            }
            .onKeyPress(.downArrow) {
                moveSelection(by: 1)
                return .handled
            }

            Rectangle()
                .fill(Theme.divider)
                .frame(height: 1)

            footer(accounts: accounts)
        }
        .background(Theme.sidebar.ignoresSafeArea())
        .defaultFocus($focus, .list)
        .onChange(of: app.searchFocusTick) {
            focus = .search
        }
        .onChange(of: ServerManager.shared.accounts.map(\.id)) {
            Task { await LibraryStore.shared.load(force: false) }
        }
    }

    // MARK: - Top drag strip (traffic lights clearance + collapse toggle)

    private var topDragStrip: some View {
        ZStack(alignment: .trailing) {
            WindowDragArea()
            Button {
                app.toggleSidebar()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 26, height: 26)
                    .background(
                        hoveredFooterButton == "collapse" ? Theme.surfaceHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hoveredFooterButton = inside ? "collapse" : (hoveredFooterButton == "collapse" ? nil : hoveredFooterButton)
            }
            .help("隐藏边栏 (⌥⌘S)")
            .padding(.trailing, 10)
        }
        .frame(height: 36)
    }

    // MARK: - Brand row (app icon + Aroha wordmark, comfortably below traffic lights)

    private var brandRow: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
                .clipShape(RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            Text("Aroha")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.top, 2)
        .padding(.bottom, 10)
    }

    // MARK: - Search bar

    private var searchField: some View {
        let isFocused = focus == .search
        return HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isFocused ? Theme.accent : Theme.tertiaryText)

            TextField("搜索", text: $app.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($focus, equals: .search)
                .onSubmit {
                    app.selection = .search
                }
                .onKeyPress(.escape) {
                    if !app.searchText.isEmpty {
                        app.searchText = ""
                    } else {
                        focus = .list
                    }
                    return .handled
                }

            if !app.searchText.isEmpty {
                Button {
                    app.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
            } else if !isFocused {
                Text("⌘K")
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Theme.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(Theme.surface.opacity(isFocused ? 1 : 0.78), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isFocused ? Theme.accent.opacity(0.7) : Theme.outline, lineWidth: 1)
        )
        .onChange(of: app.searchText) { _, text in
            if !text.trimmingCharacters(in: .whitespaces).isEmpty, app.selection != .search {
                app.selection = .search
            }
        }
    }

    // MARK: - Server library section

    @ViewBuilder
    private func serverSection(account: ServerAccount, accountsCount: Int, store: LibraryStore) -> some View {
        let isCollapsed = collapsed.contains(account.id)
        let visibleLibs = store.orderedLibraries(of: account.id, includeHidden: false)
        let allLibs = store.orderedLibraries(of: account.id, includeHidden: true)
        let hiddenCount = store.hiddenCount(of: account.id)
        let isUnreachable = ServerManager.shared.unreachable.contains(account.id)
        let sectionTitle = accountsCount > 1 ? account.effectiveName : "媒体库"

        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Button {
                    toggleCollapsed(account.id)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                            .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                            .animation(.spring(response: 0.24, dampingFraction: 0.85), value: isCollapsed)
                            .frame(width: 11)

                        Text(sectionTitle)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)

                        if isUnreachable {
                            Text("离线")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.tertiaryText)
                                .help("服务器无法连接")
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                if !allLibs.isEmpty {
                    Button {
                        managingServerId = account.id
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 20, height: 20)
                            .background(
                                hoveredHeader == account.id ? Theme.surfaceHover : Color.clear,
                                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .opacity(hoveredHeader == account.id || managingServerId == account.id || hiddenCount > 0 ? 1 : 0)
                    .help("管理媒体库")
                    .popover(
                        isPresented: Binding(
                            get: { managingServerId == account.id },
                            set: { if !$0 && managingServerId == account.id { managingServerId = nil } }
                        ),
                        arrowEdge: .trailing
                    ) {
                        ManageLibrariesPopover(account: account, store: store)
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .onHover { inside in
                hoveredHeader = inside ? account.id : (hoveredHeader == account.id ? nil : hoveredHeader)
            }
            .contextMenu {
                Button(isCollapsed ? "展开分组" : "收起分组") { toggleCollapsed(account.id) }
                if !allLibs.isEmpty {
                    Button("管理媒体库…") { managingServerId = account.id }
                }
                Button("刷新媒体库") { Task { await store.load(force: true) } }
            }

            if !isCollapsed {
                if allLibs.isEmpty {
                    if store.loading.contains(account.id) {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("正在载入…")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    } else if let e = store.errors[account.id] {
                        Button { Task { await store.load(force: true) } } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "exclamationmark.triangle")
                                    .font(.system(size: 12))
                                Text("无法连接 · 重试")
                                    .font(.system(size: 12, weight: .medium))
                            }
                            .foregroundStyle(Theme.error)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(e)
                    }
                } else {
                    ForEach(Array(visibleLibs.enumerated()), id: \.element.id) { index, lib in
                        navRow(lib.name, symbol: LibraryStore.symbol(for: lib), item: .library(lib))
                            .help(lib.name)
                            .contextMenu {
                                if index > 0 {
                                    Button {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                            store.moveLibrary(lib, in: account.id, direction: -1, includeHidden: false)
                                        }
                                    } label: {
                                        Label("上移", systemImage: "arrow.up")
                                    }
                                }
                                if index + 1 < visibleLibs.count {
                                    Button {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                            store.moveLibrary(lib, in: account.id, direction: 1, includeHidden: false)
                                        }
                                    } label: {
                                        Label("下移", systemImage: "arrow.down")
                                    }
                                }
                                Button {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        store.setHidden(lib, true)
                                    }
                                } label: {
                                    Label("隐藏此媒体库", systemImage: "eye.slash")
                                }
                                Divider()
                                Button {
                                    managingServerId = account.id
                                } label: {
                                    Label("管理媒体库…", systemImage: "slider.horizontal.3")
                                }
                            }
                    }

                    if visibleLibs.isEmpty && hiddenCount > 0 {
                        Button {
                            managingServerId = account.id
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "eye.slash")
                                    .font(.system(size: 11.5))
                                Text("已隐藏 \(hiddenCount) 个媒体库")
                                    .font(.system(size: 12))
                            }
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }

                    if store.hasLiveTV(account.id) {
                        navRow("直播", symbol: "antenna.radiowaves.left.and.right", item: .liveTV(serverId: account.id))
                    }
                }
            }
        }
    }

    // MARK: - Navigation row

    private func navRow(_ title: String, symbol: String, item: SidebarItem) -> some View {
        let selected = app.selection == item
        let hovered = hoveredItem == item

        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                app.selection = item
                app.path = []
            }
            focus = .list
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : (hovered ? Theme.secondaryText : Theme.tertiaryText))
                    .frame(width: 18, alignment: .center)

                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : Theme.onBackground.opacity(hovered ? 1 : 0.88))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? Theme.accentSoft : (hovered ? Theme.surfaceHover : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Theme.accentBorder : Color.clear, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredItem = item
            } else if hoveredItem == item {
                hoveredItem = nil
            }
        }
        .animation(.spring(response: 0.22, dampingFraction: 0.86), value: selected)
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    // MARK: - Honest two-button utility footer

    private func footer(accounts: [ServerAccount]) -> some View {
        let unreachableCount = accounts.filter { ServerManager.shared.unreachable.contains($0.id) }.count

        return HStack(spacing: 6) {
            Button {
                showServersPopover.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "server.rack")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)

                    Text("服务器")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)

                    if accounts.count > 1 {
                        Text("\(accounts.count)")
                            .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Theme.onBackground.opacity(0.07), in: Capsule())
                    } else if unreachableCount > 0 {
                        Text("离线")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(
                    (hoveredFooterButton == "servers" || showServersPopover) ? Theme.surfaceHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hoveredFooterButton = inside ? "servers" : (hoveredFooterButton == "servers" ? nil : hoveredFooterButton)
            }
            .popover(isPresented: $showServersPopover, arrowEdge: .top) {
                ServersQuickPopover(
                    accounts: accounts,
                    onAddServer: {
                        showServersPopover = false
                        app.addingServer = true
                    },
                    onManageServers: {
                        showServersPopover = false
                        openSettings()
                    },
                    onRefresh: {
                        app.refresh()
                        Task { await LibraryStore.shared.load(force: true) }
                    }
                )
            }

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(hoveredFooterButton == "settings" ? Theme.onBackground : Theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(
                        hoveredFooterButton == "settings" ? Theme.surfaceHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .onHover { inside in
                hoveredFooterButton = inside ? "settings" : (hoveredFooterButton == "settings" ? nil : hoveredFooterButton)
            }
            .help("设置 (⌘,)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
    }

    // MARK: - Keyboard navigation & collapse persistence

    private var visibleNavigableItems: [SidebarItem] {
        var items: [SidebarItem] = [.home]
        items += PluginHost.shared.sidebarPages.map { .plugin($0.id) }
        items.append(.modules)
        let store = LibraryStore.shared
        for account in ServerManager.shared.accounts where !collapsed.contains(account.id) {
            items += store.orderedLibraries(of: account.id, includeHidden: false).map { .library($0) }
            if store.hasLiveTV(account.id) {
                items.append(.liveTV(serverId: account.id))
            }
        }
        return items
    }

    private func moveSelection(by delta: Int) {
        let items = visibleNavigableItems
        guard !items.isEmpty else { return }
        if let idx = items.firstIndex(of: app.selection) {
            let next = min(max(idx + delta, 0), items.count - 1)
            if next != idx {
                withAnimation(.spring(response: 0.22, dampingFraction: 0.86)) {
                    app.selection = items[next]
                    app.path = []
                }
            }
        } else {
            app.selection = delta > 0 ? items[0] : items[items.count - 1]
        }
    }

    private func toggleCollapsed(_ serverId: String) {
        withAnimation(.spring(response: 0.25, dampingFraction: 0.86)) {
            if collapsed.contains(serverId) {
                collapsed.remove(serverId)
            } else {
                collapsed.insert(serverId)
            }
        }
        UserDefaults.standard.set(Array(collapsed), forKey: Self.collapsedDefaultsKey)
    }

    private static func loadCollapsed() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: collapsedDefaultsKey) ?? [])
    }
}

// MARK: - Servers Quick Popover

private struct ServersQuickPopover: View {
    let accounts: [ServerAccount]
    let onAddServer: () -> Void
    let onManageServers: () -> Void
    let onRefresh: () -> Void

    @State private var hoveredAction: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("媒体服务器")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(
                            hoveredAction == "refresh" ? Theme.surfaceHover : Color.clear,
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredAction = $0 ? "refresh" : (hoveredAction == "refresh" ? nil : hoveredAction) }
                .help("刷新所有服务器")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Rectangle().fill(Theme.divider).frame(height: 1)

            if accounts.isEmpty {
                Text("尚未添加服务器")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(accounts) { account in
                        let isDown = ServerManager.shared.unreachable.contains(account.id)
                        HStack(spacing: 9) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isDown ? Theme.tertiaryText : Theme.secondaryText)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.effectiveName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(isDown ? Theme.secondaryText : Theme.onBackground)
                                    .lineLimit(1)
                                Text("\(account.kind.displayName) · \(shortHost(account.url))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Theme.tertiaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text(isDown ? "离线" : "已连接")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                }
                .padding(.vertical, 4)
            }

            Rectangle().fill(Theme.divider).frame(height: 1)

            VStack(spacing: 2) {
                popoverButton(id: "add", title: "添加服务器…", symbol: "plus", action: onAddServer)
                popoverButton(id: "manage", title: "管理服务器…", symbol: "slider.horizontal.3", action: onManageServers)
            }
            .padding(6)
        }
        .frame(width: 268)
        .background(Theme.surface)
    }

    private func popoverButton(id: String, title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                hoveredAction == id ? Theme.surfaceHover : Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredAction = $0 ? id : (hoveredAction == id ? nil : hoveredAction) }
    }

    private func shortHost(_ raw: String) -> String {
        guard let url = URL(string: raw), let host = url.host else { return raw }
        if let port = url.port { return "\(host):\(port)" }
        return host
    }
}

// MARK: - Manage Libraries Popover

private struct ManageLibrariesPopover: View {
    let account: ServerAccount
    let store: LibraryStore

    var body: some View {
        let libs = store.orderedLibraries(of: account.id, includeHidden: true)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("管理媒体库")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
                if store.hasCustomization(for: account.id) {
                    Button("恢复默认") {
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            store.resetCustomization(for: account.id)
                        }
                    }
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
                    ForEach(Array(libs.enumerated()), id: \.element.id) { index, lib in
                        let hidden = store.isHidden(lib)
                        HStack(spacing: 8) {
                            Button {
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                    store.toggleHidden(lib)
                                }
                            } label: {
                                Image(systemName: hidden ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .foregroundStyle(hidden ? Theme.tertiaryText : Theme.accent)
                                    .frame(width: 22, height: 22)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(hidden ? "显示此媒体库" : "隐藏此媒体库")

                            Image(systemName: LibraryStore.symbol(for: lib))
                                .font(.system(size: 12))
                                .foregroundStyle(hidden ? Theme.tertiaryText : Theme.secondaryText)
                                .frame(width: 16)

                            Text(lib.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(hidden ? Theme.tertiaryText : Theme.onBackground)
                                .lineLimit(1)

                            Spacer(minLength: 4)

                            HStack(spacing: 2) {
                                Button {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                        store.moveLibrary(lib, in: account.id, direction: -1, includeHidden: true)
                                    }
                                } label: {
                                    Image(systemName: "chevron.up")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(index > 0 ? Theme.secondaryText : Theme.tertiaryText.opacity(0.35))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(index == 0)

                                Button {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                        store.moveLibrary(lib, in: account.id, direction: 1, includeHidden: true)
                                    }
                                } label: {
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 10.5, weight: .semibold))
                                        .foregroundStyle(index + 1 < libs.count ? Theme.secondaryText : Theme.tertiaryText.opacity(0.35))
                                        .frame(width: 22, height: 22)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .disabled(index + 1 >= libs.count)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 280)
        }
        .frame(width: 276)
        .background(Theme.surface)
    }
}
