import SwiftUI
import AppKit
import ArohaCore
import ArohaPages
import ArohaDesign
import ArohaPluginSDK

/// Restrained, opaque matte Midnight Tube macOS sidebar:
/// - Clean traffic-light top band (zero top-left brand/toggle clutter)
/// - AppKit-backed search field (`⌘K` / `⌘F` reliably grabs macOS keyboard focus)
/// - Strict-subtraction primary navigation (首页, active plugin pages, 模块), reordered by dragging
/// - Uniformly spaced collapsible multi-server library sections with ordering & hiding
/// - Honest two-button utility footer (服务器 popover + 设置)
struct SidebarView: View {
    @Bindable var app: AppState
    var onToggleSidebar: (() -> Void)? = nil

    @Namespace private var sidebarNavNS
    @FocusState private var listFocused: Bool
    @State private var searchFocused = false
    @State private var collapsed: Set<String> = Self.loadCollapsed()
    @State private var hoveredItem: SidebarItem?
    @State private var hoveredHeader: String?
    @State private var draggedLibraryId: String?
    @State private var dropTargetLibraryId: String?
    @State private var managingServerId: String?
    @State private var showServersPopover = false
    @State private var hoveredFooterButton: String?
    @State private var entriesWidth: CGFloat = 0
    /// Resets itself when the drag ends or is cancelled.
    @GestureState(resetTransaction: Transaction(animation: SidebarView.reorderMotion)) private var drag: EntryDrag?

    @Environment(\.openSettings) private var openSettings

    private static let collapsedDefaultsKey = "sidebar.collapsedServers"
    private static let entrySpace = "sidebar.entries"
    private static let rowHeight: CGFloat = 30
    private static let rowSpacing: CGFloat = 2
    private static let reorderMotion = Motion.selection

    private struct EntryDrag {
        let entry: SidebarItem
        let translation: CGFloat
    }

    var body: some View {
        let store = LibraryStore.shared
        let accounts = ServerManager.shared.accounts

        let metrics = WindowChromeMetrics.shared
        let topBarHeight = metrics.topBarHeight
        let topBarNudge = metrics.trafficLightCenterY - topBarHeight / 2

        VStack(spacing: 0) {
            // Top band matched to live traffic-light centerline + understated right-aligned collapse button.
            ZStack(alignment: .trailing) {
                WindowDragArea()
                if let onToggleSidebar {
                    SidebarToggleButton(help: "隐藏边栏 (⌥⌘S)", action: onToggleSidebar)
                        .padding(.trailing, 10)
                        .offset(y: topBarNudge)
                }
            }
            .frame(height: topBarHeight)

            if !accounts.isEmpty {
                searchField
                    .padding(.horizontal, 12)
                    .padding(.top, 4)
                    .padding(.bottom, 12)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    // Primary navigation
                    primaryNavigation

                    // Uniformly spaced multi-server library sections
                    if !accounts.isEmpty {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(accounts) { account in
                                serverSection(account: account, accountsCount: accounts.count, store: store)
                            }
                        }
                        .padding(.top, 16)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 14)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($listFocused)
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
        .frame(minWidth: 208)
        .ignoresSafeArea(.container, edges: .top)
        .background(Theme.sidebar.ignoresSafeArea())
        .defaultFocus($listFocused, true)
        .onChange(of: ServerManager.shared.accounts.map(\.id)) {
            Task { await LibraryStore.shared.load(force: false) }
        }
    }

    // MARK: - Search bar

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: FontSize.body, weight: .medium))
                .foregroundStyle(searchFocused ? Theme.accent : Theme.tertiaryText)

            SidebarSearchTextField(
                text: $app.searchText,
                isFocused: $searchFocused,
                focusTick: app.searchFocusTick,
                placeholder: "搜索",
                onTextChange: { newText in
                    let trimmed = newText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        if app.selection != .search {
                            app.previousSelectionBeforeSearch = app.selection
                            app.selection = .search
                        }
                    } else if app.selection == .search {
                        app.exitSearch()
                    }
                },
                onSubmit: {
                    if !app.searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        if app.selection != .search {
                            app.previousSelectionBeforeSearch = app.selection
                            app.selection = .search
                        }
                    }
                },
                onCancel: {
                    app.exitSearch()
                    listFocused = true
                }
            )
            .frame(height: 18)

            if !app.searchText.isEmpty {
                Button {
                    app.exitSearch()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: FontSize.body))
                        .foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
            } else if !searchFocused {
                Text("⌘K")
                    .font(.system(size: FontSize.tag, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Theme.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: Radius.tag, style: .continuous))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(Theme.surface.opacity(searchFocused ? 1 : 0.78), in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(searchFocused ? Theme.accent.opacity(0.7) : Theme.outline, lineWidth: 1)
        )
        .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        .onTapGesture {
            if !searchFocused {
                app.searchFocusTick &+= 1
            }
        }
    }

    // MARK: - Primary navigation (drag to reorder)

    private var primaryNavigation: some View {
        let entries = app.sidebarEntries
        let from = drag.flatMap { entries.firstIndex(of: $0.entry) }
        let to = from.flatMap { start in drag.map { dropIndex(from: start, translation: $0.translation, count: entries.count) } }

        return VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(entries, id: \.self) { entry in
                let dragged = drag?.entry == entry
                entryRow(entry)
                    .offset(y: dragOffset(of: entry, in: entries, from: from, to: to))
                    .zIndex(dragged ? 1 : 0)
                    // The dragged row follows the pointer as is; the others slide out of its way.
                    .animation(dragged ? nil : Self.reorderMotion, value: to)
                    // A press that stays put never becomes a drag, so the row's button gets the click as before.
                    .highPriorityGesture(reorderGesture(entry, in: entries))
            }
        }
        .coordinateSpace(.named(Self.entrySpace))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { entriesWidth = $0 }
    }

    private func dragOffset(of entry: SidebarItem, in entries: [SidebarItem], from: Int?, to: Int?) -> CGFloat {
        guard let drag, let from, let to, let index = entries.firstIndex(of: entry) else { return 0 }
        let pitch = Self.rowHeight + Self.rowSpacing
        if index == from {
            return min(max(drag.translation, -CGFloat(from) * pitch), CGFloat(entries.count - 1 - from) * pitch)
        }
        if index > from && index <= to { return -pitch }
        if index >= to && index < from { return pitch }
        return 0
    }

    @ViewBuilder
    private func entryRow(_ entry: SidebarItem) -> some View {
        switch entry {
        case .home: navRow("首页", symbol: "house", item: entry)
        case .modules: navRow("模块", symbol: "puzzlepiece.extension", item: entry)
        case .plugin(let id):
            if let page = PluginHost.shared.sidebarPages.first(where: { $0.id == id }) {
                navRow(page.title, symbol: page.symbol, item: entry)
            }
        case .search, .library, .liveTV: EmptyView()
        }
    }

    private func reorderGesture(_ entry: SidebarItem, in entries: [SidebarItem]) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .named(Self.entrySpace))
            .updating($drag) { value, drag, _ in
                drag = EntryDrag(entry: entry, translation: value.translation.height)
            }
            .onEnded { value in
                guard let from = entries.firstIndex(of: entry) else { return }
                let to = dropIndex(from: from, translation: value.translation.height, count: entries.count)
                guard to == from else {
                    withAnimation(Self.reorderMotion) {
                        app.moveSidebarEntry(entry, to: entries[to])
                    }
                    return
                }
                // A press that slipped is still a click: the drag took it from the button.
                let row = CGRect(x: 0, y: CGFloat(from) * (Self.rowHeight + Self.rowSpacing),
                                 width: entriesWidth, height: Self.rowHeight)
                if row.contains(value.location) { select(entry) }
            }
    }

    private func dropIndex(from: Int, translation: CGFloat, count: Int) -> Int {
        min(max(from + Int((translation / (Self.rowHeight + Self.rowSpacing)).rounded()), 0), count - 1)
    }

    // MARK: - Server library section (uniform 16pt section gap, 4pt header-to-row gap, 2pt row gap)

    @ViewBuilder
    private func serverSection(account: ServerAccount, accountsCount: Int, store: LibraryStore) -> some View {
        let isCollapsed = collapsed.contains(account.id)
        let visibleLibs = store.orderedLibraries(of: account.id, includeHidden: false)
        let allLibs = store.orderedLibraries(of: account.id, includeHidden: true)
        let hiddenCount = store.hiddenCount(of: account.id)
        let isUnreachable = ServerManager.shared.unreachable.contains(account.id) || LibraryCenter.shared.state(account.id).isOffline
        let sectionTitle = accountsCount > 1 ? account.effectiveName : "媒体库"

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Button {
                    toggleCollapsed(account.id)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: FontSize.mini, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                            .rotationEffect(.degrees(isCollapsed ? -90 : 0))
                            .animation(Motion.selection, value: isCollapsed)
                            .frame(width: 11)

                        Text(sectionTitle)
                            .font(.system(size: FontSize.footnote, weight: .semibold))
                            .foregroundStyle(Theme.tertiaryText)
                            .lineLimit(1)

                        if isUnreachable {
                            Text("离线")
                                .font(.system(size: FontSize.tag, weight: .medium))
                                .foregroundStyle(Theme.tertiaryText)
                                .help("无法连接")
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
                            .font(.system(size: FontSize.tag, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 20, height: 20)
                            .background(
                                hoveredHeader == account.id ? Theme.surfaceHover : Color.clear,
                                in: RoundedRectangle(cornerRadius: Radius.key, style: .continuous)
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
            .frame(height: 22)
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
                VStack(alignment: .leading, spacing: 2) {
                    if allLibs.isEmpty {
                        if store.loading.contains(account.id) {
                            HStack(spacing: 7) {
                                ProgressView().controlSize(.small)
                                Text("正在载入…")
                                    .font(.system(size: FontSize.body))
                                    .foregroundStyle(Theme.tertiaryText)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                        } else if let e = store.errors[account.id] {
                            Button { Task { await store.load(force: true) } } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "exclamationmark.triangle")
                                        .font(.system(size: FontSize.body))
                                    Text("无法连接 · 重试")
                                        .font(.system(size: FontSize.body, weight: .medium))
                                }
                                .foregroundStyle(Theme.error)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(e)
                        }
                    } else {
                        ForEach(visibleLibs) { lib in
                            let isDropTarget = dropTargetLibraryId == lib.id && draggedLibraryId != lib.id
                            navRow(lib.name, symbol: LibraryStore.symbol(for: lib), item: .library(lib))
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                                        .strokeBorder(isDropTarget ? Theme.accent : Color.clear, lineWidth: 1.5)
                                )
                                .draggable(lib.id) {
                                    HStack(spacing: 7) {
                                        Image(systemName: LibraryStore.symbol(for: lib))
                                            .font(.system(size: FontSize.body, weight: .medium))
                                        Text(lib.name)
                                            .font(.system(size: FontSize.control, weight: .medium))
                                    }
                                    .foregroundStyle(Theme.onBackground)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
                                    .onAppear { draggedLibraryId = lib.id }
                                }
                                .dropDestination(for: String.self) { items, _ in
                                    defer {
                                        dropTargetLibraryId = nil
                                        draggedLibraryId = nil
                                    }
                                    guard let draggedId = items.first, draggedId != lib.id else { return false }
                                    withAnimation(Motion.selection) {
                                        store.moveLibrary(serverId: account.id, draggedId: draggedId, toTargetId: lib.id, includeHidden: false)
                                    }
                                    return true
                                } isTargeted: { targeted in
                                    if targeted {
                                        dropTargetLibraryId = lib.id
                                    } else if dropTargetLibraryId == lib.id {
                                        dropTargetLibraryId = nil
                                    }
                                }
                                .help(lib.name)
                                .contextMenu {
                                    Button {
                                        withAnimation(Motion.edit) {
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
                                        .font(.system(size: FontSize.footnote))
                                    Text("已隐藏 \(hiddenCount) 个媒体库")
                                        .font(.system(size: FontSize.body))
                                }
                                .foregroundStyle(Theme.tertiaryText)
                                .padding(.horizontal, 10)
                                .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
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
    }

    // MARK: - Navigation row

    private func navRow(_ title: String, symbol: String, item: SidebarItem) -> some View {
        let selected = app.selection == item
        let hovered = hoveredItem == item

        return Button {
            select(item)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: FontSize.row, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : (hovered ? Theme.secondaryText : Theme.tertiaryText))
                    .frame(width: 18, alignment: .center)

                Text(title)
                    .font(.system(size: FontSize.text, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.accent : Theme.onBackground.opacity(hovered ? 1 : 0.88))
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: Self.rowHeight)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .fill(Theme.accentSoft)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                                .strokeBorder(Theme.accentBorder, lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "sidebarActivePill", in: sidebarNavNS)
                } else if hovered {
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .fill(Theme.surfaceHover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside {
                hoveredItem = item
            } else if hoveredItem == item {
                hoveredItem = nil
            }
        }
        .animation(Motion.hover, value: hovered)
    }

    /// A click on a row.
    private func select(_ item: SidebarItem) {
        withAnimation(Motion.navigate) {
            app.selection = item
            app.path = []
        }
        listFocused = true
    }

    // MARK: - Honest two-button utility footer

    private func footer(accounts: [ServerAccount]) -> some View {
        let unreachableCount = accounts.filter { ServerManager.shared.unreachable.contains($0.id) || LibraryCenter.shared.state($0.id).isOffline }.count

        return HStack(spacing: 6) {
            Button {
                showServersPopover.toggle()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "server.rack")
                        .font(.system(size: FontSize.body, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)

                    Text("服务器")
                        .font(.system(size: FontSize.control, weight: .medium))
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)

                    if accounts.count > 1 {
                        Text("\(accounts.count)")
                            .font(.system(size: FontSize.tag, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Theme.tertiaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Theme.onBackground.opacity(0.07), in: Capsule())
                    } else if unreachableCount > 0 {
                        Text("离线")
                            .font(.system(size: FontSize.tag, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                    }

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .frame(height: 30)
                .background(
                    (hoveredFooterButton == "servers" || showServersPopover) ? Theme.surfaceHover : Color.clear,
                    in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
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
                    onRefresh: { app.refreshAll() }
                )
            }

            Button {
                openSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: FontSize.row, weight: .medium))
                    .foregroundStyle(hoveredFooterButton == "settings" ? Theme.onBackground : Theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(
                        hoveredFooterButton == "settings" ? Theme.surfaceHover : Color.clear,
                        in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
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
        var items = app.sidebarEntries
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
                withAnimation(Motion.navigate) {
                    app.selection = items[next]
                    app.path = []
                }
            }
        } else {
            app.selection = delta > 0 ? items[0] : items[items.count - 1]
        }
    }

    private func toggleCollapsed(_ serverId: String) {
        withAnimation(Motion.collapse) {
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

// MARK: - Reliable AppKit Search TextField (⌘K / ⌘F focus guaranteed)

private struct SidebarSearchTextField: NSViewRepresentable {
    @Binding var text: String
    @Binding var isFocused: Bool
    var focusTick: Int
    var placeholder: String
    var onTextChange: (String) -> Void
    var onSubmit: () -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: FontSize.text)
        field.usesSingleLineMode = true
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        applyColors(field)
        field.delegate = context.coordinator
        context.coordinator.lastFocusTick = focusTick
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        context.coordinator.parent = self
        applyColors(nsView)
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if context.coordinator.lastFocusTick != focusTick {
            context.coordinator.lastFocusTick = focusTick
            Task { @MainActor in
                guard let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.currentEditor()?.selectAll(nil)
            }
        }
    }

    private func applyColors(_ field: NSTextField) {
        field.textColor = NSColor(Theme.onBackground)
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor(Theme.tertiaryText),
                .font: NSFont.systemFont(ofSize: FontSize.text),
            ]
        )
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: SidebarSearchTextField
        var lastFocusTick = 0

        init(_ parent: SidebarSearchTextField) {
            self.parent = parent
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            if !parent.isFocused {
                parent.isFocused = true
            }
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            if parent.isFocused {
                parent.isFocused = false
            }
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let value = field.stringValue
            if parent.text != value {
                parent.text = value
            }
            parent.onTextChange(value)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                parent.onCancel()
                control.window?.makeFirstResponder(nil)
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onSubmit()
                return true
            }
            return false
        }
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
                Text("服务器")
                    .font(.system(size: FontSize.control, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: FontSize.footnote, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 24, height: 24)
                        .background(
                            hoveredAction == "refresh" ? Theme.surfaceHover : Color.clear,
                            in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveredAction = $0 ? "refresh" : (hoveredAction == "refresh" ? nil : hoveredAction) }
                .help("刷新")
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 8)

            Rectangle().fill(Theme.divider).frame(height: 1)

            if accounts.isEmpty {
                Text("还没有添加")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 14)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(accounts) { account in
                        let isDown = ServerManager.shared.unreachable.contains(account.id) || LibraryCenter.shared.state(account.id).isOffline
                        HStack(spacing: 9) {
                            Image(systemName: account.kind.symbol)
                                .font(.system(size: FontSize.body, weight: .medium))
                                .foregroundStyle(isDown ? Theme.tertiaryText : Theme.secondaryText)
                                .frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.effectiveName)
                                    .font(.system(size: FontSize.control, weight: .semibold))
                                    .foregroundStyle(isDown ? Theme.secondaryText : Theme.onBackground)
                                    .lineLimit(1)
                                Text("\(account.kind.displayName) · \(shortHost(account.url))")
                                    .font(.system(size: FontSize.caption))
                                    .foregroundStyle(Theme.tertiaryText)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 6)
                            Text(isDown ? "离线" : "已连接")
                                .font(.system(size: FontSize.tag, weight: .medium))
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
                popoverButton(id: "add", title: "添加…", symbol: "plus", action: onAddServer)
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
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: FontSize.control, weight: .medium))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                hoveredAction == id ? Theme.surfaceHover : Color.clear,
                in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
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

    @State private var draggedId: String?
    @State private var dropTargetId: String?
    @State private var hoveredId: String?

    var body: some View {
        let libs = store.orderedLibraries(of: account.id, includeHidden: true)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("管理媒体库")
                    .font(.system(size: FontSize.text, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                Spacer()
                if store.hasCustomization(for: account.id) {
                    Button("恢复默认") {
                        withAnimation(Motion.edit) {
                            store.resetCustomization(for: account.id)
                        }
                    }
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
                    ForEach(libs) { lib in
                        let hidden = store.isHidden(lib)
                        let isTarget = dropTargetId == lib.id && draggedId != lib.id
                        let isHovered = hoveredId == lib.id

                        HStack(spacing: 8) {
                            Image(systemName: "line.3.horizontal")
                                .font(.system(size: FontSize.caption, weight: .medium))
                                .foregroundStyle(Theme.tertiaryText)
                                .frame(width: 16)

                            Image(systemName: LibraryStore.symbol(for: lib))
                                .font(.system(size: FontSize.body))
                                .foregroundStyle(hidden ? Theme.tertiaryText : Theme.secondaryText)
                                .frame(width: 16)

                            Text(lib.name)
                                .font(.system(size: FontSize.control, weight: .medium))
                                .foregroundStyle(hidden ? Theme.tertiaryText : Theme.onBackground)
                                .lineLimit(1)

                            Spacer(minLength: 6)

                            Button {
                                withAnimation(Motion.visibility) {
                                    store.toggleHidden(lib)
                                }
                            } label: {
                                Image(systemName: hidden ? "eye.slash" : "eye")
                                    .font(.system(size: FontSize.body))
                                    .foregroundStyle(hidden ? Theme.tertiaryText : Theme.accent)
                                    .frame(width: 24, height: 24)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(hidden ? "显示此媒体库" : "隐藏此媒体库")
                        }
                        .padding(.horizontal, 10)
                        .frame(height: 32)
                        .background(
                            isTarget
                                ? Theme.accentSoft
                                : (isHovered ? Theme.surfaceHover : Color.clear),
                            in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                                .strokeBorder(isTarget ? Theme.accent : Color.clear, lineWidth: 1.5)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                        .onHover { inside in
                            if inside { hoveredId = lib.id } else if hoveredId == lib.id { hoveredId = nil }
                        }
                        .draggable(lib.id) {
                            HStack(spacing: 7) {
                                Image(systemName: LibraryStore.symbol(for: lib))
                                    .font(.system(size: FontSize.body, weight: .medium))
                                Text(lib.name)
                                    .font(.system(size: FontSize.control, weight: .medium))
                            }
                            .foregroundStyle(Theme.onBackground)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
                            .onAppear { draggedId = lib.id }
                        }
                        .dropDestination(for: String.self) { items, _ in
                            defer {
                                dropTargetId = nil
                                draggedId = nil
                            }
                            guard let sourceId = items.first, sourceId != lib.id else { return false }
                            withAnimation(Motion.selection) {
                                store.moveLibrary(serverId: account.id, draggedId: sourceId, toTargetId: lib.id, includeHidden: true)
                            }
                            return true
                        } isTargeted: { targeted in
                            if targeted {
                                dropTargetId = lib.id
                            } else if dropTargetId == lib.id {
                                dropTargetId = nil
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .frame(maxHeight: 280)
        }
        .frame(width: 276)
        .background(Theme.surface)
    }
}
