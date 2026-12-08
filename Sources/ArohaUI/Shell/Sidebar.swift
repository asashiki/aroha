import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

/// v1's Mac sidebar: search, 首页, plugin pages, 模块; then each server's libraries (with 直播 where the server has
/// live TV); the account / server switcher at the foot.
struct SidebarView: View {
    @Bindable var app: AppState
    @FocusState private var searchFocused: Bool
    @State private var collapsed: Set<String> = []
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let store = LibraryStore.shared
        let accounts = ServerManager.shared.accounts
        VStack(spacing: 0) {
        searchField
        List {
            Section {
                row("首页", "house", .home)
                ForEach(PluginHost.shared.sidebarPages) { page in
                    row(page.title, page.symbol, .plugin(page.id))
                }
                row("模块", "puzzlepiece.extension", .modules)
            }
            ForEach(accounts) { account in
                let libs = store.libraries(of: account.id).filter { $0.collectionType != "livetv" }
                Section(isExpanded: Binding(get: { !collapsed.contains(account.id) },
                                            set: { if $0 { collapsed.remove(account.id) } else { collapsed.insert(account.id) } })) {
                    if libs.isEmpty {
                        if store.loading.contains(account.id) {
                            HStack(spacing: 6) { ProgressView().controlSize(.small); Text("正在载入…").foregroundStyle(Theme.tertiaryText) }
                        } else if let e = store.errors[account.id] {
                            Button { Task { await store.load(force: true) } } label: {
                                Label("无法连接 · 重试", systemImage: "exclamationmark.triangle").foregroundStyle(Theme.error)
                            }
                            .buttonStyle(.plain)
                            .help(e)
                        }
                    }
                    ForEach(libs) { lib in
                        row(lib.name, LibraryStore.symbol(for: lib), .library(lib)).help(lib.name)
                    }
                    if store.hasLiveTV(account.id) {
                        row("直播", "antenna.radiowaves.left.and.right", .liveTV(serverId: account.id))
                    }
                } header: {
                    HStack(spacing: 5) {
                        Text(accounts.count > 1 ? account.name : "媒体库")
                        if ServerManager.shared.unreachable.contains(account.id) {
                            Circle().fill(Theme.error).frame(width: 6, height: 6).help("服务器无法连接")
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        footer
        }
        .onChange(of: app.searchFocusTick) { searchFocused = true }
        // The window would give the field the keyboard at launch; the list keeps it until ⌘F or a click.
        .task { try? await Task.sleep(for: .milliseconds(150)); searchFocused = false; NSApp.keyWindow?.makeFirstResponder(nil) }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
            TextField("搜索", text: $app.searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($searchFocused)
                .onSubmit { app.selection = .search }
            if !app.searchText.isEmpty {
                Button { app.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Theme.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 6)
        .onChange(of: app.searchText) { _, text in
            if !text.trimmingCharacters(in: .whitespaces).isEmpty, app.selection != .search { app.selection = .search }
        }
    }

    /// A row drawn selected like the Mac's sidebar selection (v1: a button with the list's selection colours).
    private func row(_ title: String, _ symbol: String, _ item: SidebarItem) -> some View {
        let selected = app.selection == item
        return Button {
            app.selection = item
            app.path = []
        } label: {
            Label(title, systemImage: symbol)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .listItemTint(Theme.onBackground)
        .listRowBackground(
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(selected ? Color(nsColor: .unemphasizedSelectedContentBackgroundColor) : .clear)
                .padding(.horizontal, 10)
        )
    }

    private var footer: some View {
        let accounts = ServerManager.shared.accounts
        let first = accounts.first
        let name = first?.userName ?? first?.name ?? "未登录"
        return Menu {
            ForEach(accounts) { a in
                let down = ServerManager.shared.unreachable.contains(a.id)
                Label("\(a.name) · \(a.kind.displayName)\(down ? "（无法连接）" : "")", systemImage: down ? "exclamationmark.triangle" : "server.rack")
            }
            if !accounts.isEmpty { Divider() }
            Button("添加服务器…") { app.addingServer = true }
            Button("刷新") { app.refresh(); Task { await LibraryStore.shared.load(force: true) } }
            Divider()
            Button("设置…") { openSettings() }
        } label: {
            HStack(spacing: 9) {
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(Color(rgb: 0x6E3AA8), in: Circle())
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if accounts.count > 1 {
                        Text("\(accounts.count) 台服务器").font(.caption2).foregroundStyle(Theme.tertiaryText)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
