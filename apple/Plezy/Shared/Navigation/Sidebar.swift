import SwiftUI
import PlezyKit

#if !os(tvOS)
/// The sidebar (the Mac; iPad before iOS 18): the destinations, then Libraries' libraries (the visible ones, under their
/// servers' names where the list groups them by server (`railSections`), then a collapsed Hidden libraries group, which
/// a click on its title opens or closes as one on its chevron does; a library shows Libraries with it selected), and at
/// its bottom the offline or refused-account line and the running profile (`ProfileHeader`). The libraries stand for
/// Libraries, which has no row of its own; Downloads has its row among the destinations where the device keeps them,
/// offline beside Settings alone. The selected row is the one the screen on top
/// belongs to (`AppShell.selectionBinding`); a click on it picks it again (its stack back to its root, or out to it
/// from a screen pushed elsewhere). On the Mac the rows are buttons, the selected one drawn as the list's selection is,
/// and the list has no selection of its own: the split view takes a change of its sidebar list's selection as a
/// navigation and empties the detail column's path, and a page opened from one destination can move the highlight to
/// another's row (a movie opened from Search highlights Movies), which closed the page as it opened.
struct Sidebar: View {
    let app: AppModel
    let destinations: [TopLevelDestination]
    let libraries: StoreModel<LibrariesScreenStore, LibrariesUiState>?
    @Binding var selection: ShellTab
    /// The Mac's player covers the window (`AppShell`): the list goes meanwhile, as AppKit's outline would otherwise
    /// stay in the window's Tab order, disabled or not, and take Tab away from the player's controls.
    var covered = false

    @State private var hiddenOpen = false
    #if os(macOS)
    /// The list has the keyboard's focus (a click on a row, Tab), where Up and Down pick the row before or after the
    /// selected one, as a selecting list's arrows do.
    @FocusState private var listFocused: Bool
    @Namespace private var navNS
    @State private var shell = ArohaShell.shared
    #endif

    var body: some View {
        // The list scrolls above the pinned footer (a short window's list ends at it, nothing draws under it).
        VStack(spacing: 0) {
            if covered {
                Spacer(minLength: 0)
            } else {
                #if os(macOS)
                ArohaSidebarBrand()
                ArohaSidebarSearch(app: app)
                #endif
                list
            }
            VStack(alignment: .leading, spacing: 12) {
                ShellNoticeLine(app: app, compact: true)
                #if !os(macOS)
                ProfileHeader(app: app)
                    .padding(.leading, 19)
                    .padding(.trailing, 16)
                #endif
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .padding(.bottom, 16)
        }
        #if os(macOS)
        .background(Palette.sidebar.ignoresSafeArea())
        #endif
    }

    #if os(macOS)
    @AppStorage("aroha.sidebar.librariesOpen") private var librariesOpen = true
    /// Aroha: servers folded in the sidebar, and the owner's own names for them (by the server's name), as JSON.
    @AppStorage("aroha.sidebar.foldedServers") private var foldedServersJSON = "[]"
    @AppStorage("aroha.sidebar.serverAliases") private var serverAliasesJSON = "{}"
    @State private var renamingServer: String?
    @State private var renameText = ""
    private var foldedServers: Set<String> {
        get { Set((try? JSONDecoder().decode([String].self, from: Data(foldedServersJSON.utf8))) ?? []) }
        nonmutating set { foldedServersJSON = String(decoding: (try? JSONEncoder().encode(newValue.sorted())) ?? Data("[]".utf8), as: UTF8.self) }
    }
    private var serverAliases: [String: String] {
        get { (try? JSONDecoder().decode([String: String].self, from: Data(serverAliasesJSON.utf8))) ?? [:] }
        nonmutating set { serverAliasesJSON = String(decoding: (try? JSONEncoder().encode(newValue)) ?? Data("{}".utf8), as: UTF8.self) }
    }
    #endif

    private var list: some View {
        #if os(macOS)
        // Aroha: drawn rows with a single Magpie-style spring-gliding selection pill.
        ScrollView {
            VStack(alignment: .leading, spacing: 2) { arohaRows }
                .padding(.horizontal, 10)
                .padding(.top, 4)
                .padding(.bottom, 12)
                .animation(.spring(response: 0.28, dampingFraction: 0.82), value: activeKey)
        }
        .scrollContentBackground(.hidden)
        .scrollIndicators(.never)
        .focusable()
        .focusEffectDisabled()
        .focused($listFocused)
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            step(press.key == .downArrow ? 1 : -1)
            return .handled
        }
        .alert("重命名服务器", isPresented: Binding(get: { renamingServer != nil }, set: { if !$0 { renamingServer = nil } })) {
            TextField("显示名称", text: $renameText)
            Button("保存") {
                if let server = renamingServer {
                    let name = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    var m = serverAliases
                    m[server] = name.isEmpty || name == server ? nil : name
                    serverAliases = m
                }
                renamingServer = nil
            }
            Button("取消", role: .cancel) { renamingServer = nil }
        } message: {
            Text("只改 Aroha 侧栏里的显示名，不动服务器本身。原名：\(renamingServer ?? "")")
        }
        #else
        List(selection: Binding(get: { selection }, set: { if let tab = $0 { selection = tab } })) { listRows }
        #endif
    }

    #if os(macOS)
    private enum ArohaNavKey: Hashable {
        case destination(TopLevelDestination)
        case page(ArohaShell.Page)
        case library(String)
    }

    /// One unified active selection state across destinations, Aroha pages, and libraries.
    private var activeKey: ArohaNavKey {
        if let page = shell.page { return .page(page) }
        switch selection {
        case .destination(let d): return .destination(d)
        case .library(let key): return .library(key)
        default: return .destination(.home)
        }
    }

    /// Picks the row `by` rows after the active one (before, when negative), stopping at the first and the last.
    private func step(_ by: Int) {
        var keys: [ArohaNavKey] = rows.map { .destination($0) }
        if ArohaModule.bangumi.isOn { keys.append(.page(.watching)) }
        keys += tailRows.filter { $0 != .settings }.map { .destination($0) }
        keys.append(.page(.modules))
        keys += tailRows.filter { $0 == .settings }.map { .destination($0) }
        if librariesOpen, let libraries, destinations.contains(.libraries) {
            let state = libraries.state.state
            let sections = state.railSections(hiddenOnes: false).filter { !$0.rows.isEmpty }
            let folded = sections.count > 1 ? foldedServers : []
            keys += sections.filter { !folded.contains($0.heading ?? "") }.flatMap { $0.rows }.map { .library($0.library.globalKey) }
        }
        guard !keys.isEmpty else { return }
        let next = keys.firstIndex(of: activeKey).map { min(max($0 + by, 0), keys.count - 1) } ?? 0
        guard keys[next] != activeKey else { return }
        switch keys[next] {
        case .destination(let d): pick(.destination(d))
        case .library(let key): pick(.library(key))
        case .page(let page): pickPage(page)
        }
    }

    private func pick(_ tab: ShellTab) {
        listFocused = true
        selection = tab
    }

    private func pickPage(_ page: ArohaShell.Page) {
        listFocused = true
        shell.page = page
        if let pushed = app.navigator.backStack.value.dropFirst().first {
            _ = app.navigator.pop(route: pushed)
        }
    }

    @ViewBuilder
    private var arohaRows: some View {
        ForEach(rows, id: \.self) { d in
            SidebarPillRow(
                title: d.label,
                symbol: d.systemImage,
                selected: activeKey == .destination(d),
                navNS: navNS
            ) { pick(.destination(d)) }
                .accessibilityIdentifier(d.accessibilityId)
        }
        if ArohaModule.bangumi.isOn {
            SidebarPillRow(
                title: "追番",
                symbol: "star.square.on.square",
                selected: activeKey == .page(.watching),
                navNS: navNS
            ) { pickPage(.watching) }
                .accessibilityIdentifier("nav.aroha.watching")
        }
        ForEach(tailRows.filter { $0 != .settings }, id: \.self) { d in
            SidebarPillRow(
                title: d.label,
                symbol: d.systemImage,
                selected: activeKey == .destination(d),
                navNS: navNS
            ) { pick(.destination(d)) }
                .accessibilityIdentifier(d.accessibilityId)
        }
        SidebarPillRow(
            title: "模块",
            symbol: "puzzlepiece.extension",
            selected: activeKey == .page(.modules),
            navNS: navNS
        ) { pickPage(.modules) }
            .accessibilityIdentifier("nav.aroha.modules")
        ForEach(tailRows.filter { $0 == .settings }, id: \.self) { d in
            SidebarPillRow(
                title: d.label,
                symbol: d.systemImage,
                selected: activeKey == .destination(d),
                navNS: navNS
            ) { pick(.destination(d)) }
                .accessibilityIdentifier(d.accessibilityId)
        }
        if let libraries, destinations.contains(.libraries) {
            let state = libraries.state.state
            let sections = state.railSections(hiddenOnes: false).filter { !$0.rows.isEmpty }
            if !sections.isEmpty {
                HStack(spacing: 4) {
                    Button {
                        withAnimation(.snappy(duration: 0.22)) { librariesOpen.toggle() }
                    } label: {
                        HStack(spacing: 4) {
                            Text("媒体库")
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                                .rotationEffect(.degrees(librariesOpen ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button { openManageLibraries() } label: { Image(systemName: "slider.horizontal.3") }
                        .buttonStyle(.plain)
                        .help("管理媒体库：排序、显示或隐藏")
                        .accessibilityIdentifier("nav.manageLibraries")
                }
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Palette.onSurfaceVariant)
                .padding(.horizontal, 10)
                .padding(.top, 16)
                .padding(.bottom, 4)
                if librariesOpen {
                    ForEach(Array(sections.enumerated()), id: \.offset) { sectionIndex, section in
                        let serverName = section.heading ?? ""
                        let grouped = sections.count > 1 && !serverName.isEmpty
                        if grouped {
                            let folded = foldedServers.contains(serverName)
                            Button {
                                withAnimation(.snappy(duration: 0.22)) {
                                    var f = foldedServers
                                    if folded { f.remove(serverName) } else { f.insert(serverName) }
                                    foldedServers = f
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .rotationEffect(.degrees(folded ? 0 : 90))
                                    Text(serverAliases[serverName] ?? serverName).lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(Palette.onSurfaceVariant.opacity(0.8))
                            .padding(.horizontal, 10)
                            .padding(.top, sectionIndex == 0 ? 4 : 10)
                            .padding(.bottom, 2)
                            .help(serverAliases[serverName] == nil ? serverName : "\(serverName)（服务器原名）")
                            .contextMenu {
                                Button("重命名…") {
                                    renameText = serverAliases[serverName] ?? serverName
                                    renamingServer = serverName
                                }
                                if serverAliases[serverName] != nil {
                                    Button("恢复原名") { var m = serverAliases; m[serverName] = nil; serverAliases = m }
                                }
                            }
                        }
                        if !grouped || !foldedServers.contains(serverName) {
                        ForEach(section.rows, id: \.library.globalKey) { row in
                            let key = row.library.globalKey
                            SidebarPillRow(
                                title: row.library.title,
                                symbol: Self.librarySymbol(row),
                                selected: activeKey == .library(key),
                                navNS: navNS
                            ) { pick(.library(key)) }
                                .help(row.library.title)
                                .accessibilityIdentifier("nav.library.\(row.library.title)")
                                .contextMenu {
                                    Button("隐藏") { libraries.store.setHidden(globalKey: key, hide: true) }
                                    Button("管理媒体库…") { openManageLibraries() }
                                }
                                // Drag a library onto another's place to reorder; Home and Libraries follow the same order.
                                .draggable(key)
                                .dropDestination(for: String.self) { keys, _ in
                                    guard let moved = keys.first, moved != key,
                                          let index = state.libraries.firstIndex(where: { $0.globalKey == key }) else { return false }
                                    libraries.store.moveLibrary(globalKey: moved, toIndex: Int32(index))
                                    return true
                                }
                        }
                        }
                    }
                    .transition(.opacity)
                }
            }
        }
    }
    #endif

    @ViewBuilder
    private var listRows: some View {
        Section {
            ForEach(rows, id: \.self) { destination in
                row(Label(destination.label, systemImage: destination.systemImage), tab: .destination(destination))
                    .accessibilityIdentifier(destination.accessibilityId)
            }
            #if os(macOS)
            if ArohaModule.bangumi.isOn {
                ArohaSidebarPageRow(title: "追番", symbol: "star.square.on.square", page: .watching)
            }
            ForEach(tailRows.filter { $0 != .settings }, id: \.self) { destination in
                row(Label(destination.label, systemImage: destination.systemImage), tab: .destination(destination))
                    .accessibilityIdentifier(destination.accessibilityId)
            }
            ArohaSidebarPageRow(title: "模块", symbol: "puzzlepiece.extension", page: .modules)
            ForEach(tailRows.filter { $0 == .settings }, id: \.self) { destination in
                row(Label(destination.label, systemImage: destination.systemImage), tab: .destination(destination))
                    .accessibilityIdentifier(destination.accessibilityId)
            }
            #endif
        }
        if let libraries, destinations.contains(.libraries) {
            let state = libraries.state.state
            let sections = state.railSections(hiddenOnes: false)
            // No Libraries heading over nothing (libraries still loading, or none); Hidden libraries alone go under one.
            let shown = sections.isEmpty && !state.hidden.isEmpty ? [(heading: String?.none, rows: [LibraryListEntryRow]())] : sections
            ForEach(Array(shown.enumerated()), id: \.offset) { index, section in
                librarySection(section.heading ?? T.shared.libraries.title) {
                    ForEach(section.rows, id: \.library.globalKey) { row in
                        libraryLabel(row)
                            #if os(macOS)
                            .contextMenu {
                                Button("在侧栏和首页隐藏") { libraries.store.setHidden(globalKey: row.library.globalKey, hide: true) }
                                Button("管理媒体库…") { openManageLibraries() }
                            }
                            #endif
                    }
                    #if os(macOS)
                    // Drag a library up or down to reorder it; the order is the one Home and Libraries use too.
                    .onMove { from, to in
                        guard let source = from.first else { return }
                        let rows = section.rows
                        let landing = rows[min(to > source ? to - 1 : to, rows.count - 1)].library.globalKey
                        guard let index = state.libraries.firstIndex(where: { $0.globalKey == landing }) else { return }
                        libraries.store.moveLibrary(globalKey: rows[source].library.globalKey, toIndex: Int32(index))
                    }
                    #endif
                    if index == shown.count - 1, !state.hidden.isEmpty, Self.listsHidden {
                        DisclosureGroup(isExpanded: $hiddenOpen) {
                            ForEach(state.railEntries(hiddenOnes: true).compactMap(\.libraryRow), id: \.library.globalKey) { row in
                                libraryLabel(row)
                            }
                        } label: {
                            // A click on the title opens or closes the group, as one on its chevron does; the keys and
                            // VoiceOver open and close it as the group's.
                            Button {
                                withAnimation { hiddenOpen.toggle() }
                            } label: {
                                Text(T.shared.libraries.hiddenLibrariesCount(count: String(state.hidden.count)))
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("nav.hiddenLibraries")
                        }
                    }
                }
            }
        }
    }

    /// A row picking `tab`: on the Mac a button, drawn selected while `tab` is the selection; elsewhere the list's row,
    /// which the list reports only on a change of selection, so a click on the selected row picks it again here.
    private func row(_ label: Label<Text, Image>, tab: ShellTab) -> some View {
        #if os(macOS)
        let selected = selection == tab && ArohaShell.shared.page == nil
        return Button {
            listFocused = true
            ArohaShell.shared.page = nil
            selection = tab
        } label: {
            label.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // The Mac draws sidebar icons in the system accent colour; the palette's own instead: the row's tint.
        .listItemTint(Palette.onBackground)
        // The list's selection colours: emphasized while the list has the keyboard.
        .listRowBackground(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selected ? Color(nsColor: listFocused ? .selectedContentBackgroundColor : .unemphasizedSelectedContentBackgroundColor) : .clear)
                .padding(.horizontal, 10)
        )
        .accessibilityAddTraits(selected ? .isSelected : [])
        #else
        return label
            .listItemTint(Palette.onBackground)
            .tag(tab)
            .simultaneousGesture(TapGesture().onEnded {
                if selection == tab { selection = tab }
            })
        #endif
    }

    /// The destinations' rows: Libraries' only where no libraries stand for it (no libraries' store).
    private var rows: [TopLevelDestination] {
        #if os(macOS)
        // Aroha: Explore (Plex's catalog sources) is not ours; Downloads and Settings sit at the list's end.
        let kept = destinations.filter { $0 != .explore && $0 != .downloads && $0 != .settings && $0 != .search }
        #else
        let kept = destinations
        #endif
        guard libraries != nil else { return kept }
        return kept.filter { $0 != .libraries }
    }

    /// A libraries section: on the Mac one that folds away from its heading, with Manage libraries beside it.
    @ViewBuilder
    private func librarySection(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        #if os(macOS)
        Section(isExpanded: $librariesOpen) {
            content()
        } header: {
            HStack {
                Text(title)
                Spacer()
                Button { openManageLibraries() } label: { Image(systemName: "slider.horizontal.3") }
                    .buttonStyle(.plain)
                    .help("管理媒体库：排序、隐藏")
                    .accessibilityIdentifier("nav.manageLibraries")
            }
        }
        #else
        Section(title) { content() }
        #endif
    }

    #if os(macOS)
    /// Aroha: hidden libraries stay out of the sidebar (Manage libraries shows them).
    private static let listsHidden = false
    #else
    private static let listsHidden = true
    #endif

    #if os(macOS)
    private func openManageLibraries() {
        ArohaShell.shared.page = nil
        app.navigator.navigate(route: RouteSettingsPage(page: .manageLibraries, arg: nil))
    }

    /// The list's last rows: Downloads where its module is on (or offline, where it is all there is), then Settings.
    private var tailRows: [TopLevelDestination] {
        destinations.filter { ($0 == .downloads && (ArohaModule.downloads.isOn || app.shell.state.offline)) || $0 == .settings }
    }
    #endif

    private func libraryLabel(_ row: LibraryListEntryRow) -> some View {
        self.row(Label(row.library.title, systemImage: Self.librarySymbol(row)), tab: .library(row.library.globalKey))
            .accessibilityIdentifier("nav.library.\(row.library.title)")
            // A name the column's width cuts short shows whole on hover.
            .help(row.library.title)
    }

    private static func librarySymbol(_ row: LibraryListEntryRow) -> String {
        #if os(macOS)
        ArohaLibrarySymbol.of(row.library.title, fallback: row.library.kind.librarySymbol)
        #else
        row.library.kind.librarySymbol
        #endif
    }
}

#if os(macOS)
/// Magpie-style sidebar row: a single elevated card pill glides smoothly via `@Namespace` + `matchedGeometryEffect`;
/// hovering brightens the label and icon subtly without clunky grey hover boxes fighting the pill.
private struct SidebarPillRow: View {
    let title: String
    let symbol: String
    let selected: Bool
    let navNS: Namespace.ID
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: selected ? .medium : .regular))
                    .foregroundStyle(iconColor)
                    .frame(width: 18)
                Text(title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(labelColor)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarPillButtonStyle())
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Palette.surfaceContainer)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(pillBorder, lineWidth: 0.5)
                    )
                    .shadow(color: pillShadow, radius: colorScheme == .dark ? 3 : 2, y: 1)
                    .matchedGeometryEffect(id: "aroha.sidebar.pill", in: navNS)
            }
        }
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var iconColor: Color {
        if selected { return Palette.onBackground }
        return hovering ? Palette.onBackground.opacity(0.88) : Palette.onSurfaceVariant
    }

    private var labelColor: Color {
        if selected { return Palette.onBackground }
        return hovering ? Palette.onBackground : Palette.onSurfaceSecondary
    }

    private var pillBorder: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.08)
            : Color.black.opacity(0.06)
    }

    private var pillShadow: Color {
        colorScheme == .dark
            ? Color.black.opacity(0.32)
            : Color.black.opacity(0.07)
    }
}

private struct SidebarPillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.72 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}
#endif
#endif

#if os(iOS)
/// The running profile in iPad's sidebar bottom bar, which centres what it holds: only its drawing moves, to the
/// destinations' icons, so the bar lays out exactly as it does around the bare profile (a layout placing it at the
/// bar's edge kept the sidebar laying out without end).
struct SidebarBarProfile: View {
    let app: AppModel

    /// Where the bar placed the profile's leading edge, on screen.
    @State private var placed: CGFloat?

    /// The destinations' icons' leading edge, from the sidebar's.
    private static let iconInset: CGFloat = 33

    var body: some View {
        ProfileHeader(app: app)
            .padding(.trailing, Self.iconInset + 16)
            .offset(x: placed.map { Self.iconInset - $0 } ?? 0)
            // Read outside the offset: the place the bar gave it, which the offset doesn't move.
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minX } action: { placed = $0 }
            .padding(.bottom, 32)
    }
}
#endif

/// The running profile's avatar and name at the sidebar's foot (iPad, the Mac): a menu of the other profiles (a lock
/// where a PIN guards one), then Manage profiles, Settings and Log out (`UserMenuStore`); off while a switch runs.
/// Identifiers `nav.profile`, its entries `nav.profile.<i>`, `nav.profile.<manage|settings|logout>`.
struct ProfileHeader: View {
    let app: AppModel

    /// The avatar's side: 32 pt at the default text size, following Dynamic Type as the name beside it does.
    @ScaledMetric(relativeTo: .headline) private var avatarSide: CGFloat = 32

    init(app: AppModel) {
        self.app = app
    }

    var body: some View {
        let state = app.userMenu.state
        let store = app.session.userMenu
        // A divider between the groups, not sections: a menu's section drops its entries' accessibility identifiers.
        Menu {
            ForEach(Array(state.profiles.enumerated()), id: \.offset) { index, profile in
                Button { store.switchTo(id: profile.id) } label: {
                    Label(profile.name, systemImage: profile.locked ? "lock.fill" : "person.crop.circle")
                }
                .accessibilityIdentifier("nav.profile.\(index)")
            }
            if !state.profiles.isEmpty { Divider() }
            ForEach(state.actions, id: \.self) { action in
                let (probe, symbol) = Self.entry(action)
                Button(role: action == .logout ? .destructive : nil) { store.act(action: action) } label: {
                    Label(action.label, systemImage: symbol)
                }
                .accessibilityIdentifier("nav.profile.\(probe)")
            }
        } label: {
            HStack(spacing: 10) {
                if let active = state.active {
                    ProfileAvatar(name: active.name, url: active.avatarUrl, size: avatarSide)
                    Text(active.name).font(.headline).lineLimit(1)
                } else {
                    Image(systemName: "person.crop.circle.fill").font(.system(size: avatarSide - 2))
                    Text(T.shared.profiles.sectionTitle).font(.headline).lineLimit(1)
                }
            }
            .foregroundStyle(Palette.onBackground)
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .disabled(state.switching)
        .accessibilityLabel(state.active?.name ?? T.shared.profiles.sectionTitle)
        .accessibilityIdentifier("nav.profile")
    }

    private static func entry(_ action: UserMenuAction) -> (String, String) {
        switch action {
        case .manageProfiles: ("manage", "person.2")
        case .settings: ("settings", "gearshape")
        case .logout: ("logout", "rectangle.portrait.and.arrow.right")
        }
    }
}

/// The line over the screens while the app is offline (Reconnect) or a server refuses the account (Sign in again for a
/// rejected token; nothing to do for a refused account): its symbol in the error colour and its words in the text
/// colour on the raised surface; nothing otherwise. Across the top of the screens on iPhone, iPad and Apple TV, at the
/// sidebar's foot on the Mac (`compact`). Identifiers `offline.reconnect`, `app.authBanner.expired`, `.denied`,
/// `.signIn`.
struct ShellNoticeLine: View {
    let app: AppModel
    var compact = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if app.shell.state.offline {
                let reconnecting = app.reconnect.state.reconnecting
                row(systemImage: "icloud.slash", text: T.shared.downloads.syncRuleOffline, id: "shell.offline") {
                    Button(T.shared.common.reconnect) { app.session.reconnect.reconnect() }
                        .disabled(reconnecting)
                        .accessibilityIdentifier("offline.reconnect")
                }
            }
            if let state = app.authErrorBanner.state {
                if let expired = state.sessionExpired {
                    row(systemImage: "lock.fill", text: expired, id: "app.authBanner.expired") {
                        // Not again while the expired server's sign-in is open below.
                        if state.signInAgain {
                            Button(T.shared.connections.signInAgain) { app.session.signInAgain() }
                                .accessibilityIdentifier("app.authBanner.signIn")
                        }
                    }
                }
                if let denied = state.accessDenied {
                    row(systemImage: "nosign", text: denied, id: "app.authBanner.denied") { EmptyView() }
                }
            }
        }
        #if os(tvOS)
        // Up from the screen below reaches the line's button.
        .focusSection()
        #endif
    }

    private func row(systemImage: String, text: String, id: String, @ViewBuilder action: () -> some View) -> some View {
        let label = Label {
            Text(text).foregroundStyle(Palette.onBackground).accessibilityIdentifier(id)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(Palette.error)
        }
        .font(.footnote)
        .lineLimit(2)
        return Group {
            if compact {
                VStack(alignment: .leading, spacing: 6) {
                    label
                    action().controlSize(.small)
                }
                .padding(.horizontal, 19)
            } else {
                HStack(spacing: 12) {
                    label.frame(maxWidth: .infinity, alignment: .leading)
                    action()
                        #if os(iOS)
                        .glassButtonStyle()
                        .controlSize(.small)
                        #endif
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Palette.surfaceContainerHigh.ignoresSafeArea(edges: .top))
            }
        }
        .accessibilityElement(children: .contain)
    }
}

extension View {
    /// What the profile menu shows over the app: "Switching profile…" while a switch runs, Log out's question, a failed
    /// switch's message (a toast in the band `relay` names). Identifier `nav.switching`.
    func userMenuNotices(_ app: AppModel, relay: ToastRelay) -> some View {
        modifier(UserMenuNotices(app: app, relay: relay))
    }
}

private struct UserMenuNotices: ViewModifier {
    let app: AppModel
    let relay: ToastRelay

    func body(content: Content) -> some View {
        let state = app.userMenu.state
        let store = app.session.userMenu
        content
            .overlay {
                if state.switching {
                    ZStack {
                        Palette.background.opacity(0.85).ignoresSafeArea()
                        ProgressView(T.shared.profiles.switchingProfile)
                    }
                    .accessibilityIdentifier("nav.switching")
                }
            }
            .confirmation(state.confirm?.dialog, onConfirm: { store.confirm() }, onCancel: { store.dismissConfirm() })
            .toast(state.message, id: "nav.profile.message", in: relay) { store.messageShown() }
    }
}
