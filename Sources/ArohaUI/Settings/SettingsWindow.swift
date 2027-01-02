import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArohaCore
import ArohaPages
import ArohaDesign
import ArohaPlayer

/// The menu can target an existing Settings window or one not yet created.
@MainActor @Observable
private final class SettingsDestination {
    static let shared = SettingsDestination()
    var selection: SettingsWindow.Category = .servers
    var updatesRequest = 0
}

public extension SettingsRootView {
    static func selectAbout() {
        SettingsDestination.shared.selection = .about
        SettingsDestination.shared.updatesRequest += 1
    }
}

/// ⌘, window: spacious macOS sidebar-style Settings center.
struct SettingsWindow: View {
    enum Category: String, CaseIterable, Identifiable {
        case servers, appearance, playback, subtitles, ai, screenshots, storage, about
        var id: String { rawValue }
        var title: String {
            switch self {
            case .servers: "媒体服务器"
            case .appearance: "外观"
            case .playback: "播放"
            case .subtitles: "字幕"
            case .ai: "AI 服务"
            case .screenshots: "截图"
            case .storage: "存储与备份"
            case .about: "关于"
            }
        }
        var symbol: String {
            switch self {
            case .servers: "server.rack"
            case .appearance: "paintbrush"
            case .playback: "play.rectangle"
            case .subtitles: "captions.bubble"
            case .ai: "sparkles"
            case .screenshots: "camera"
            case .storage: "internaldrive"
            case .about: "info.circle"
            }
        }
    }

    private var selection: Category { SettingsDestination.shared.selection }
    @Namespace private var sidebarNS

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Theme.divider).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    detail
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(SettingsDestination.shared.updatesRequest)
            .background(Theme.background)
        }
        .frame(width: 780, height: 560)
        .tint(Theme.accent)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("设置")
                .font(.system(size: FontSize.text, weight: .semibold))
                .foregroundStyle(Theme.tertiaryText)
                .padding(.horizontal, 12)
                .padding(.top, 16)
                .padding(.bottom, 8)
            ForEach(Category.allCases) { cat in
                SidebarCategoryRow(category: cat, selected: selection == cat, namespace: sidebarNS) {
                    withAnimation(Motion.choice) {
                        SettingsDestination.shared.selection = cat
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .animation(Motion.choice, value: selection)
        .padding(.horizontal, 10)
        .frame(width: 186)
        .frame(maxHeight: .infinity)
        .background(Theme.sidebar)
    }

    @ViewBuilder
    private var detail: some View {
        switch selection {
        case .servers: ServersSettings()
        case .appearance: AppearanceSettings()
        case .playback: PlaybackSettings()
        case .subtitles: SubtitleSettings()
        case .ai: AIServiceSettings()
        case .screenshots: ScreenshotSettings()
        case .storage: StorageSettings()
        case .about: AboutSettings()
        }
    }
}

private struct SidebarCategoryRow: View {
    let category: SettingsWindow.Category
    let selected: Bool
    let namespace: Namespace.ID
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: category.symbol)
                    .font(.system(size: FontSize.row, weight: .medium))
                    .foregroundStyle(selected ? Theme.accent : Theme.secondaryText)
                    .frame(width: 18)
                Text(category.title)
                    .font(.system(size: FontSize.text, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.onBackground : Theme.secondaryText)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .fill(Theme.accentSoft)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                                .strokeBorder(Theme.accentBorder, lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "settingsSidebarPill", in: namespace)
                } else if hovering {
                    RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                        .fill(Theme.surfaceHover)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

private struct SettingsSegmentedControl<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, item in
                let active = selection == item.0
                Button {
                    withAnimation(Motion.selection) {
                        selection = item.0
                    }
                } label: {
                    Text(item.1)
                        .font(.system(size: FontSize.body, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? Theme.onBackground : Theme.tertiaryText)
                        .frame(maxWidth: .infinity)
                        .frame(height: 24)
                        .background {
                            if active {
                                RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                                    .fill(Theme.surface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                                            .strokeBorder(Theme.outline, lineWidth: 0.75)
                                    )
                                    .shadow(color: Theme.shadow.opacity(0.08), radius: 1.5, y: 1)
                                    .matchedGeometryEffect(id: "settingsSeg", in: ns)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Radius.track, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.track, style: .continuous).strokeBorder(Theme.outline, lineWidth: 0.75))
        .animation(Motion.selection, value: selection)
    }
}

// MARK: - Shared Settings Primitives

struct SettingsSection<Content: View>: View {
    let title: String?
    @ViewBuilder let content: Content

    init(_ title: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let title {
                Text(title)
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
            }
            ArohaListBox { content }
        }
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder let trailing: Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: FontSize.text, weight: .medium))
                    .foregroundStyle(Theme.onBackground)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: FontSize.footnote))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

struct SettingsAccentButtonStyle: ButtonStyle {
    var compact: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        BodyView(configuration: configuration, compact: compact)
    }

    private struct BodyView: View {
        let configuration: Configuration
        let compact: Bool

        var body: some View {
            configuration.label
                .font(.system(size: compact ? FontSize.body : FontSize.control, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, compact ? 11 : 13)
                .frame(height: compact ? 26 : 28)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                .opacity(configuration.isPressed ? 0.82 : 1)
                .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
        }
    }
}

struct SettingsTrashButton: View {
    var help = "移除服务器"
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: FontSize.body, weight: .medium))
                .foregroundStyle(hovering ? Theme.error : Theme.tertiaryText)
                .frame(width: 24, height: 24)
                .background(hovering ? Theme.error.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
    }
}

@MainActor
private func applyAppAppearance(_ mode: String) {
    switch mode {
    case "light": NSApp?.appearance = NSAppearance(named: .aqua)
    case "dark": NSApp?.appearance = NSAppearance(named: .darkAqua)
    default: NSApp?.appearance = nil
    }
}

// MARK: - 1. Servers

struct ServersSettings: View {
    @State private var adding = false
    @State private var editing: ServerAccount?
    @State private var removing: ServerAccount?
    @State private var status: [String: Bool] = [:]
    @State private var checking = false
    @State private var matching: Matching?

    private struct Matching: Identifiable {
        let account: ServerAccount
        let isOpen: Bool
        var id: String { account.id }
    }

    var body: some View {
        let accounts = ServerManager.shared.accounts
        let hasServer = accounts.contains { !$0.kind.isLibrary }
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                Text("媒体服务器").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)
                Spacer()
                Button {
                    Task { await check() }
                } label: {
                    if checking {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("检查中…")
                        }
                    } else {
                        Label("检查连接", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(checking || !hasServer)
                Button("添加…") { adding = true }
                    .buttonStyle(SettingsAccentButtonStyle())
            }

            if accounts.isEmpty {
                ArohaListBox {
                    VStack(spacing: 10) {
                        Image(systemName: "server.rack")
                            .font(.system(size: FontSize.status))
                            .foregroundStyle(Theme.tertiaryText)
                        Text("还没有添加服务器或文件夹")
                            .font(.system(size: FontSize.text, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                        Button("添加…") { adding = true }
                            .buttonStyle(SettingsAccentButtonStyle(compact: true))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 32)
                }
            } else {
                SettingsSection("已添加") {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { idx, a in
                        if idx > 0 { ArohaHairline() }
                        if a.kind.isLibrary { libraryRow(a, index: idx, total: accounts.count) } else { serverRow(a, index: idx, total: accounts.count) }
                    }
                }
            }
        }
        .task { await check() }
        .sheet(isPresented: $adding) {
            AddServerSheet()
                .onDisappear { Task { await check() } }
        }
        .sheet(item: $editing) { account in
            if account.kind.isLibrary {
                LibraryEditSheet(account: account)
            } else {
                ServerEditorSheet(account: account) {
                    Task { await check() }
                }
            }
        }
        .sheet(item: $matching) { LibraryMatchSheet(account: $0.account, isOpen: $0.isOpen) }
        .confirmationDialog(
            "移除「\(removing?.effectiveName ?? "")」？",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })
        ) {
            Button("移除", role: .destructive) {
                if let r = removing {
                    if r.kind.isLibrary { LibraryCenter.shared.remove(r.id) } else { ServerManager.shared.remove(r.id) }
                    MediaCache.shared.remove(prefix: "\(r.id)/")
                    Task { await LibraryStore.shared.load(force: true) }
                    AppState.shared.refresh()
                }
                removing = nil
            }
        } message: {
            Text(removing?.kind.isLibrary == true ? "文件不会删除。" : "将退出登录并删除本机保存的令牌与密码。")
        }
    }

    private func libraryRow(_ a: ServerAccount, index: Int, total: Int) -> some View {
        let state = LibraryCenter.shared.state(a.id)
        return LibrarySourceRow(
            account: a, state: state, edit: { editing = a }, remove: { removing = a },
            scan: { if state.activity == nil { LibraryCenter.shared.scan(a.id) } else { LibraryCenter.shared.stop(a.id) } },
            match: { matching = Matching(account: a, isOpen: $0) }
        ) { orderButtons(index: index, total: total) }
    }

    private func serverRow(_ a: ServerAccount, index: Int, total: Int) -> some View {
        HStack(spacing: 10) {
            Button {
                editing = a
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(a.effectiveName)
                            .font(.system(size: FontSize.row, weight: .semibold))
                            .foregroundStyle(Theme.onBackground)
                            .lineLimit(1)
                        Text(a.kind.displayName)
                            .font(.system(size: FontSize.tag, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: Radius.tag, style: .continuous))
                    }
                    Text("\(a.userName ?? a.userId) · \(a.url)")
                        .font(.system(size: FontSize.footnote))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            reachLabel(a.id)

            orderButtons(index: index, total: total)

            Button("编辑") { editing = a }
                .controlSize(.small)

            SettingsTrashButton { removing = a }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    @ViewBuilder
    private func orderButtons(index: Int, total: Int) -> some View {
        if total > 1 {
            HStack(spacing: 2) {
                orderButton("chevron.up", "上移", isEnd: index == 0) {
                    ServerManager.shared.move(fromOffsets: IndexSet(integer: index), toOffset: index - 1)
                }
                orderButton("chevron.down", "下移", isEnd: index == total - 1) {
                    ServerManager.shared.move(fromOffsets: IndexSet(integer: index), toOffset: index + 2)
                }
            }
        }
    }

    private func orderButton(_ symbol: String, _ help: String, isEnd: Bool, _ move: @escaping () -> Void) -> some View {
        Button(action: move) {
            Image(systemName: symbol).font(.system(size: FontSize.caption, weight: .medium))
                .foregroundStyle(isEnd ? Theme.tertiaryText.opacity(0.35) : Theme.tertiaryText)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isEnd)
        .help(help)
    }

    @ViewBuilder
    private func reachLabel(_ id: String) -> some View {
        switch status[id] {
        case true?:
            Text("已连接")
                .font(.system(size: FontSize.footnote, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
        case false?:
            Text("无法连接")
                .font(.system(size: FontSize.footnote, weight: .medium))
                .foregroundStyle(Theme.error)
        case nil:
            Text("检测中…")
                .font(.system(size: FontSize.footnote))
                .foregroundStyle(Theme.tertiaryText)
        }
    }

    private func check() async {
        checking = true
        defer { checking = false }
        status = [:]
        await withTaskGroup(of: (String, Bool).self) { g in
            for a in ServerManager.shared.accounts where !a.kind.isLibrary {
                let client = ServerManager.shared.client(a.id)
                g.addTask {
                    guard let client else { return (a.id, false) }
                    do { _ = try await client.libraries(); return (a.id, true) } catch { return (a.id, false) }
                }
            }
            for await (id, ok) in g {
                status[id] = ok
                if ok { ServerManager.shared.unreachable.remove(id) } else { ServerManager.shared.unreachable.insert(id) }
            }
        }
    }
}

/// Full in-place editor for a server account: alias, URL, username, saved password (reveal & copy), and re-auth.
private struct ServerEditorSheet: View {
    let account: ServerAccount
    let onSaved: () -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var displayName: String
    @State private var url: String
    @State private var userName: String
    @State private var password: String
    @State private var revealPassword = false
    @State private var copiedPassword = false
    @State private var busy = false
    @State private var testing = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    init(account: ServerAccount, onSaved: @escaping () -> Void) {
        self.account = account
        self.onSaved = onSaved
        _displayName = State(initialValue: account.displayName ?? "")
        _url = State(initialValue: account.url)
        _userName = State(initialValue: account.userName ?? "")
        _password = State(initialValue: Credentials.password(for: account.id) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("编辑服务器").font(.title3.weight(.semibold)).foregroundStyle(Theme.onBackground)
                    Text("\(account.kind.displayName) · \(account.name)").font(.system(size: FontSize.body)).foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.tertiaryText)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
            }

            ArohaListBox {
                editorRow("自定义名称") {
                    TextField(account.name.isEmpty ? "服务器默认名称" : account.name, text: $displayName)
                        .textFieldStyle(.plain)
                }
                ArohaHairline()
                editorRow("服务器地址") {
                    TextField("https://media.example.com:8096", text: $url)
                        .textFieldStyle(.plain)
                }
                ArohaHairline()
                editorRow("用户名") {
                    TextField("用户名", text: $userName)
                        .textFieldStyle(.plain)
                }
                ArohaHairline()
                editorRow("已保存密码") {
                    HStack(spacing: 8) {
                        Group {
                            if revealPassword {
                                TextField("未保存密码", text: $password)
                            } else {
                                SecureField("未保存密码", text: $password)
                            }
                        }
                        .textFieldStyle(.plain)

                        Button {
                            revealPassword.toggle()
                        } label: {
                            Image(systemName: revealPassword ? "eye.slash" : "eye")
                                .font(.system(size: FontSize.control))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .help(revealPassword ? "隐藏密码" : "显示密码")

                        Button {
                            copyPassword()
                        } label: {
                            HStack(spacing: 3) {
                                Image(systemName: copiedPassword ? "checkmark" : "doc.on.doc")
                                    .font(.system(size: FontSize.footnote))
                                if copiedPassword {
                                    Text("已复制").font(.system(size: FontSize.caption))
                                }
                            }
                            .foregroundStyle(copiedPassword ? Theme.accent : Theme.secondaryText)
                        }
                        .buttonStyle(.plain)
                        .disabled(password.isEmpty)
                        .help("复制密码")
                    }
                }
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle.fill")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.accent)
            }

            HStack(spacing: 8) {
                Button {
                    Task { await testConnection() }
                } label: {
                    if testing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("测试连接")
                    }
                }
                .disabled(busy || testing)

                Spacer()

                Button("仅保存") {
                    save(reauthenticate: false)
                }
                .disabled(busy || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                let canReauth = !(busy || account.kind == .plex || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button {
                    save(reauthenticate: true)
                } label: {
                    if busy {
                        ProgressView().controlSize(.small).tint(Theme.onAccent).frame(width: 90)
                    } else {
                        Text("重新验证并保存")
                    }
                }
                .buttonStyle(SettingsAccentButtonStyle())
                .opacity(canReauth ? 1 : 0.45)
                .disabled(!canReauth)
            }
        }
        .padding(22)
        .frame(width: 490)
        .background(Theme.background)
    }

    private func editorRow<Field: View>(_ label: String, @ViewBuilder field: () -> Field) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.system(size: FontSize.control, weight: .medium))
                .foregroundStyle(Theme.secondaryText)
                .frame(width: 82, alignment: .leading)
            field()
                .font(.system(size: FontSize.text))
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }

    private func copyPassword() {
        guard !password.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(password, forType: .string)
        copiedPassword = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            copiedPassword = false
        }
    }

    private func testConnection() async {
        testing = true
        errorMessage = nil
        statusMessage = nil
        defer { testing = false }
        guard let client = ServerManager.shared.client(account.id) else {
            errorMessage = "找不到此服务器的登录令牌，请点击「重新验证并保存」。"
            return
        }
        do {
            let libs = try await client.libraries()
            statusMessage = "连接正常（\(libs.count) 个媒体库）"
        } catch {
            errorMessage = "连接失败：\(error.localizedDescription)"
        }
    }

    private func save(reauthenticate: Bool) {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        statusMessage = nil
        let normalizedURL = ServerSignInHooks.normalised(url)
        Task {
            defer { busy = false }
            do {
                try await ServerManager.shared.updateAccount(
                    account.id,
                    displayName: displayName,
                    url: normalizedURL,
                    userName: userName,
                    password: password,
                    reauthenticate: reauthenticate
                )
                await LibraryStore.shared.load(force: true)
                AppState.shared.refresh()
                onSaved()
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: - 2. Appearance

struct AppearanceSettings: View {
    @AppStorage(SettingKey.appearanceMode.rawValue) private var appearanceMode = "system"
    @AppStorage(SettingKey.posterDensity.rawValue) private var density = "regular"
    @AppStorage(SettingKey.artworkQuality.rawValue) private var artworkQuality = ArtworkQuality.high.rawValue
    @AppStorage(SettingKey.showWatchedBadges.rawValue) private var watched = true
    @AppStorage(SettingKey.startPage.rawValue) private var startPage = "home"

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("外观").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)

            SettingsSection("界面主题") {
                SettingsRow("外观模式") {
                    SettingsSegmentedControl(
                        options: [("system", "跟随系统"), ("light", "浅色"), ("dark", "深色")],
                        selection: $appearanceMode
                    )
                    .frame(width: 224)
                }
                // Only modules bring more than the app's own.
                if ThemeState.shared.skins.count > 1 {
                    ArohaHairline()
                    SkinPicker()
                }
            }

            SettingsSection("海报与图片") {
                SettingsRow("海报密度") {
                    SettingsSegmentedControl(
                        options: PosterDensity.allCases.map { ($0.rawValue, $0.label) },
                        selection: $density
                    )
                    .frame(width: 224)
                }
                ArohaHairline()
                SettingsRow("图片清晰度") {
                    SettingsSegmentedControl(
                        options: ArtworkQuality.allCases.map { ($0.rawValue, $0.label) },
                        selection: $artworkQuality
                    )
                    .frame(width: 224)
                }
                ArohaHairline()
                SettingsRow("显示「已看」标记") {
                    Toggle("", isOn: $watched)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
            }

            SettingsSection("启动") {
                SettingsRow("启动时打开") {
                    Picker("", selection: $startPage) {
                        Text("首页").tag("home")
                        ForEach(ServerManager.shared.accounts) { a in
                            let libs = LibraryStore.shared.libraries(of: a.id).filter { $0.collectionType != "livetv" }
                            if !libs.isEmpty {
                                Section(a.effectiveName) {
                                    ForEach(libs) { l in Text(l.name).tag("library:\(l.itemId)") }
                                }
                            }
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220, alignment: .trailing)
                }
            }
        }
        .onChange(of: appearanceMode) { _, mode in applyAppAppearance(mode) }
    }
}

/// A small window in every skin's colours.
private struct SkinPicker: View {
    var body: some View {
        let state = ThemeState.shared
        VStack(alignment: .leading, spacing: 10) {
            Text("皮肤")
                .font(.system(size: FontSize.text, weight: .medium))
                .foregroundStyle(Theme.onBackground)
            FlowLayout(spacing: 12, lineSpacing: 12) {
                ForEach(state.skins) { skin in
                    let isChosen = skin.id == state.skin.id
                    Button {
                        withAnimation(Motion.appear) { state.choose(skin.id) }
                    } label: {
                        VStack(spacing: 6) {
                            SkinPreview(skin: skin)
                                .padding(3)
                                .overlay(RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                                    .strokeBorder(isChosen ? Theme.accent : .clear, lineWidth: 2))
                            Text(skin.name)
                                .font(.system(size: FontSize.caption, weight: isChosen ? .semibold : .regular))
                                .foregroundStyle(isChosen ? Theme.onBackground : Theme.tertiaryText)
                                .lineLimit(1)
                                .frame(width: 84)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(skin.name)
                    .accessibilityAddTraits(isChosen ? .isSelected : [])
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

// MARK: - 3. Playback

struct PlaybackSettings: View {
    @AppStorage(SettingKey.hardwareDecoding.rawValue) private var hwdec = true
    @AppStorage(SettingKey.resumeBehaviour.rawValue) private var resume = "ask"
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipCredits = false
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var autoNext = true
    @AppStorage(SettingKey.seekShort.rawValue) private var seekShort = 10.0
    @AppStorage(SettingKey.seekLong.rawValue) private var seekLong = 60.0
    @AppStorage(SettingKey.audioDelay.rawValue) private var audioDelay = 0.0
    @AppStorage(SettingKey.defaultAudioLanguage.rawValue) private var audioLang = ""
    @AppStorage(SettingKey.defaultSubtitleLanguage.rawValue) private var subLang = SubtitleStyle.defaultLanguages
    @AppStorage(SettingKey.mpvConf.rawValue) private var mpvConf = ""
    @State private var editingConf = false

    static let languages: [(String, String)] = [
        ("", "跟随片源默认"), (SubtitleStyle.defaultLanguages, "中文"), ("jpn,ja", "日语"), ("eng,en", "英语"),
        ("kor,ko", "韩语"), ("cht,tc,zh-hant", "繁体中文"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("播放").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)

            SettingsSection("解码与续播") {
                SettingsRow("硬件解码（VideoToolbox）") {
                    Toggle("", isOn: $hwdec).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                ArohaHairline()
                SettingsRow("有播放进度时") {
                    Picker("", selection: $resume) {
                        Text("从上次位置继续").tag("ask")
                        Text("总是从头播放").tag("start")
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                ArohaHairline()
                SettingsRow("自动播放下一集") {
                    Toggle("", isOn: $autoNext).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
            }

            SettingsSection("跳过") {
                SettingsRow("自动跳过片头") {
                    Toggle("", isOn: $skipIntro).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                ArohaHairline()
                SettingsRow("自动跳过片尾") {
                    Toggle("", isOn: $skipCredits).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
            }

            SettingsSection("快进快退") {
                SettingsRow("短跳（← →）") {
                    HStack(spacing: 8) {
                        Text("\(Int(seekShort)) 秒").font(.system(size: FontSize.control).monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        Stepper("", value: $seekShort, in: 1...60, step: 1).labelsHidden()
                    }
                }
                ArohaHairline()
                SettingsRow("长跳（Shift + ← →）") {
                    HStack(spacing: 8) {
                        Text("\(Int(seekLong)) 秒").font(.system(size: FontSize.control).monospacedDigit()).foregroundStyle(Theme.secondaryText)
                        Stepper("", value: $seekLong, in: 10...600, step: 10).labelsHidden()
                    }
                }
            }

            SettingsSection("音频与语言") {
                SettingsRow("音频延迟") {
                    HStack(spacing: 8) {
                        Text(String(format: "%+.2f 秒", audioDelay))
                            .font(.system(size: FontSize.control).monospacedDigit())
                            .foregroundStyle(Theme.secondaryText)
                        Stepper("", value: $audioDelay, in: -5...5, step: 0.05).labelsHidden()
                    }
                }
                ArohaHairline()
                SettingsRow("默认音轨语言") {
                    Picker("", selection: $audioLang) {
                        ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                ArohaHairline()
                SettingsRow("默认字幕语言", subtitle: "手动选择的上下字幕会按作品记住。") {
                    Picker("", selection: $subLang) {
                        ForEach(Self.languages, id: \.0) { Text($0.1).tag($0.0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }

            SettingsSection("高级") {
                DisclosureGroup(isExpanded: $editingConf) {
                    TextEditor(text: $mpvConf)
                        .font(.system(size: FontSize.body, design: .monospaced))
                        .frame(minHeight: 120)
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous).strokeBorder(Theme.outline))
                        .padding(.top, 8)
                } label: {
                    Text("自定义 mpv.conf")
                        .font(.system(size: FontSize.text, weight: .medium))
                        .foregroundStyle(Theme.onBackground)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }
}

// MARK: - 4. Subtitles

struct SubtitleSettings: View {
    @AppStorage(SettingKey.subtitleScale.rawValue) private var scale = 1.0
    @AppStorage(SettingKey.subtitlePosition.rawValue) private var position = 100.0
    @AppStorage(SettingKey.subtitleFont.rawValue) private var font = ""
    @AppStorage(SettingKey.subtitleColor.rawValue) private var color = "#FFFFFF"
    @AppStorage(SettingKey.subtitleBorder.rawValue) private var border = 3.0

    private static let fonts: [String] = NSFontManager.shared.availableFontFamilies
    private static let swatches: [String] = ["#FFFFFF", "#F5E17A", "#8FD3FF", "#A8F0C6"]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("字幕").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)
                Spacer()
                Button("重置") {
                    scale = 1
                    position = 100
                    font = ""
                    color = "#FFFFFF"
                    border = 3
                    syncToPlayer()
                }
                .controlSize(.small)
            }

            SettingsSection("样式") {
                sliderRow("字号", value: $scale, in: 0.5...2.5, step: 0.05, label: String(format: "%.0f%%", scale * 100))
                ArohaHairline()
                sliderRow("垂直位置", value: $position, in: 50...100, step: 1, label: "\(Int(position))")
                ArohaHairline()
                sliderRow("描边粗细", value: $border, in: 0...6, step: 0.5, label: String(format: "%.1f", border))
                ArohaHairline()
                SettingsRow("字体") {
                    Picker("", selection: $font) {
                        Text("默认").tag("")
                        ForEach(Self.fonts, id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 220, alignment: .trailing)
                }
                ArohaHairline()
                SettingsRow("文字颜色") {
                    HStack(spacing: 8) {
                        ForEach(Self.swatches, id: \.self) { hex in
                            Button {
                                color = hex
                            } label: {
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(Theme.shadow.opacity(0.25), lineWidth: 0.75))
                                    .overlay {
                                        if color.uppercased() == hex {
                                            Circle().strokeBorder(Theme.accent, lineWidth: 2).padding(-2)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                        ColorPicker("", selection: Binding(
                            get: { Color(hex: color) },
                            set: { color = Self.hex($0) }
                        ), supportsOpacity: false)
                        .labelsHidden()
                    }
                }
            }

            SettingsSection("预览") {
                ZStack(alignment: .bottom) {
                    LinearGradient(colors: [Color(rgb: 0x222A35), Color(rgb: 0x101318)], startPoint: .top, endPoint: .bottom)
                    Text("字幕预览 Subtitle preview")
                        .font(.custom(font.isEmpty ? "PingFang SC" : font, size: 18 * scale).weight(.semibold))
                        .foregroundStyle(Color(hex: color))
                        .shadow(color: .black, radius: border * 0.6)
                        .shadow(color: .black, radius: border * 0.3)
                        .padding(.bottom, 10 + (100 - position) * 1.1)
                }
                .frame(height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        .onChange(of: scale) { syncToPlayer() }
        .onChange(of: position) { syncToPlayer() }
        .onChange(of: font) { syncToPlayer() }
        .onChange(of: color) { syncToPlayer() }
        .onChange(of: border) { syncToPlayer() }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
                Spacer()
                Text(label).font(.system(size: FontSize.control).monospacedDigit()).foregroundStyle(Theme.secondaryText)
            }
            ArohaSlider(value: value, in: range, step: step)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func syncToPlayer() {
        var style = SubtitleStyle()
        style.scale = scale
        style.position = position
        style.font = font
        style.color = color
        style.borderSize = border
        PlayerModel.shared.setSubtitleStyle(style)
    }

    static func hex(_ c: Color) -> String {
        guard let n = NSColor(c).usingColorSpace(.sRGB) else { return "#FFFFFF" }
        return String(format: "#%02X%02X%02X", Int(n.redComponent * 255), Int(n.greenComponent * 255), Int(n.blueComponent * 255))
    }
}

// MARK: - 5. Screenshots

struct ScreenshotSettings: View {
    @AppStorage(SettingKey.screenshotShortcut.rawValue) private var shortcut = ScreenshotShortcut.defaultKey
    @AppStorage(SettingKey.screenshotIncludeSubtitles.rawValue) private var subs = false
    @AppStorage(SettingKey.screenshotIncludeDanmaku.rawValue) private var includeDanmaku = false
    @AppStorage(SettingKey.screenshotWatermark.rawValue) private var watermark = false
    @AppStorage(SettingKey.screenshotFolder.rawValue) private var folder = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("截图").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)

            SettingsSection {
                let reserved = ScreenshotShortcut.pluginKeys()
                SettingsRow(String(localized: "截图快捷键"),
                            subtitle: reserved.contains(shortcut) ? String(localized: "此键已被模块占用，可用 ⇧⌘S 截图")
                                : String(localized: "⇧⌘S 始终可截图，⇧S 切换字幕")) {
                    HStack(spacing: 8) {
                        Picker("截图快捷键", selection: $shortcut) {
                            ForEach(ScreenshotShortcut.keys, id: \.self) { key in
                                Text(verbatim: key).tag(key).disabled(reserved.contains(key))
                            }
                            Divider()
                            Text("关闭单键").tag("")
                        }
                        .labelsHidden().frame(width: 94)
                        if shortcut != ScreenshotShortcut.defaultKey {
                            Button("恢复默认") { shortcut = ScreenshotShortcut.defaultKey }.controlSize(.small)
                        }
                    }
                }
                ArohaHairline()
                SettingsRow("截图包含字幕") {
                    Toggle("", isOn: $subs).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                ArohaHairline()
                SettingsRow("截图包含弹幕") {
                    Toggle("", isOn: $includeDanmaku).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                ArohaHairline()
                SettingsRow("截图添加水印") {
                    Toggle("", isOn: $watermark).toggleStyle(.switch).controlSize(.small).labelsHidden()
                }
                ArohaHairline()
                SettingsRow("保存位置") {
                    HStack(spacing: 8) {
                        Text(folder.isEmpty ? "图片 / Aroha" : (folder as NSString).abbreviatingWithTildeInPath)
                            .font(.system(size: FontSize.body))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("选择…") { choose() }.controlSize(.small)
                        if !folder.isEmpty {
                            Button("默认") { folder = "" }.controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "选择"
        if p.runModal() == .OK, let url = p.url { folder = url.path }
    }
}

// MARK: - 6. Storage & Backup

struct StorageSettings: View {
    @AppStorage(SettingKey.artworkCacheMB.rawValue) private var artworkCacheMB = 1024
    @State private var dataSize: Int64?
    @State private var artworkSize: Int64?
    @State private var includeServers = true
    @State private var backupNotice: String?
    @State private var backupError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("存储与备份").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)

            SettingsSection("缓存") {
                SettingsRow("媒体资料缓存") {
                    HStack(spacing: 10) {
                        Text(dataSize.map(Format.bytes) ?? "计算中…")
                            .font(.system(size: FontSize.control).monospacedDigit())
                            .foregroundStyle(Theme.secondaryText)
                        Button("清除") {
                            MediaCache.shared.clearAll()
                            AppState.shared.toast("已清除媒体资料缓存")
                            Task { await measure() }
                        }
                        .controlSize(.small)
                    }
                }
                ArohaHairline()
                SettingsRow("海报与背景图缓存") {
                    HStack(spacing: 10) {
                        Text(artworkSize.map(Format.bytes) ?? "计算中…")
                            .font(.system(size: FontSize.control).monospacedDigit())
                            .foregroundStyle(Theme.secondaryText)
                        Button("清除") {
                            ArtworkPipeline.clear()
                            AppState.shared.toast("已清除图片缓存")
                            Task { await measure() }
                        }
                        .controlSize(.small)
                    }
                }
                ArohaHairline()
                SettingsRow("图片缓存上限") {
                    Picker("", selection: $artworkCacheMB) {
                        Text("512 MB").tag(512)
                        Text("1 GB").tag(1024)
                        Text("2 GB").tag(2048)
                        Text("4 GB").tag(4096)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
                ArohaHairline()
                SettingsRow("日志与数据文件夹") {
                    Button("在访达中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([ArohaPaths.appSupport])
                    }
                    .controlSize(.small)
                }
            }

            SettingsSection("设置备份") {
                SettingsRow("导出时包含服务器列表", subtitle: "不含令牌与密码") {
                    Toggle("", isOn: $includeServers)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                }
                ArohaHairline()
                HStack(spacing: 10) {
                    Button {
                        exportSettings()
                    } label: {
                        Label("导出设置…", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        importSettings()
                    } label: {
                        Label("导入设置…", systemImage: "square.and.arrow.down")
                    }
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            if let backupError {
                Label(backupError, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.error)
            } else if let backupNotice {
                Label(backupNotice, systemImage: "checkmark.circle.fill")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.accent)
            }
        }
        .task { await measure() }
        .onChange(of: artworkCacheMB) { _, mb in
            ArtworkPipeline.updateCacheLimit(megabytes: mb)
        }
    }

    private func measure() async {
        try? await Task.sleep(for: .milliseconds(150))
        dataSize = MediaCache.shared.sizeOnDisk
        artworkSize = await Task.detached(priority: .utility) { ArtworkPipeline.diskSize() }.value
    }

    private func exportSettings() {
        backupError = nil
        backupNotice = nil
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "aroha-settings.json"
        panel.prompt = "导出"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try SettingsBackup.exportJSON(includeServers: includeServers)
            try data.write(to: url, options: .atomic)
            backupNotice = "已导出设置至 \(url.lastPathComponent)"
            AppState.shared.toast("已导出设置")
        } catch {
            backupError = "导出失败：\(error.localizedDescription)"
        }
    }

    private func importSettings() {
        backupError = nil
        backupNotice = nil
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "导入"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            let summary = try SettingsBackup.importJSON(data)
            applyAppAppearance(Settings.string(.appearanceMode, default: "system"))
            ThemeState.shared.reload()
            PlayerModel.shared.setSubtitleStyle(.load())
            ArtworkPipeline.updateCacheLimit(megabytes: Settings.int(.artworkCacheMB, default: 1024))
            LibraryStore.shared.reloadPreferences()
            AppState.shared.sidebarOrder = LibraryStore.readStringList(.sidebarOrder)
            PlayerModules.shared.reload()
            Task { await LibraryStore.shared.load(force: true) }
            AppState.shared.refresh()
            let serverPart = summary.serversImported > 0 ? "、\(summary.serversImported) 台服务器" : ""
            backupNotice = "已导入 \(summary.settingsCount) 项设置\(serverPart)"
            AppState.shared.toast(backupNotice ?? "已导入设置")
        } catch {
            backupError = "导入失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - 7. About

public enum UpdateCheckStatus: Equatable, Sendable {
    /// `ready`: downloaded, and installed when the app quits.
    case idle, checking, current, noUpdate, updating, waiting, ready, failed(String)
}

@MainActor public protocol UpdateSettings: AnyObject, Sendable {
    var available: Bool { get }
    var status: UpdateCheckStatus { get }
    var automaticChecks: Bool { get set }
    func check()
    func cancelCheck()
}

public extension EnvironmentValues {
    @Entry var arohaUpdates: (any UpdateSettings)? = nil
}

struct AboutSettings: View {
    @Environment(\.arohaUpdates) private var updates
    private struct Component: Identifiable {
        var id: String { name }
        let name: String; let licence: String; let note: String
        /// Full licence text in the app's resources.
        var text: String? = nil
    }
    private let components: [Component] = [
        .init(name: "libmpv", licence: "GPL-2.0+", note: "播放内核"),
        .init(name: "FFmpeg", licence: "GPL-3.0+", note: "解码与封装"),
        .init(name: "libass", licence: "ISC", note: "ASS/SSA 字幕渲染"),
        .init(name: "Nuke", licence: "MIT", note: "图片加载与缓存"),
        .init(name: "Sparkle", licence: "MIT", note: "应用更新"),
        .init(name: "TinyASR", licence: "GPL-3.0+", note: "本机语音识别"),
        .init(name: "Silero VAD", licence: "MIT", note: "判断哪里有人说话"),
        .init(name: "WebRTC (LiveKitWebRTC)", licence: "BSD-3-Clause / Apache-2.0", note: "语音通话",
              text: "licenses/WebRTC.txt"),
        .init(name: "RNNoise", licence: "BSD-3-Clause", note: "通话降噪", text: "licenses/RNNoise.txt"),
        .init(name: "Anime4K", licence: "MIT", note: "动画画质增强着色器"),
        .init(name: "ArtCNN", licence: "MIT", note: "画质增强着色器"),
        .init(name: "NVIDIA Image Scaling (NVScaler)", licence: "MIT", note: "缩放着色器"),
        .init(name: "Go Noto 字体", licence: "SIL OFL 1.1", note: "字幕字体"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("关于").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)

            SettingsSection {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Aroha").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)
                        Text("版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0")")
                            .font(.system(size: FontSize.control))
                            .foregroundStyle(Theme.secondaryText)
                        Text("GPL-3.0 开源软件")
                            .font(.system(size: FontSize.footnote))
                            .foregroundStyle(Theme.tertiaryText)
                    }
                    Spacer()
                    if let updates { UpdateCheckControl(updates: updates) }
                }
                .padding(14)
                if let updates {
                    ArohaHairline()
                    SettingsRow("自动更新", subtitle: "在后台下载，退出应用时安装。") {
                        Toggle("", isOn: Binding(get: { updates.automaticChecks }, set: { updates.automaticChecks = $0 }))
                            .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    }
                }
            }

            SettingsSection("开源组件") {
                ForEach(Array(components.enumerated()), id: \.element.id) { idx, c in
                    if idx > 0 { ArohaHairline() }
                    SettingsRow(c.name, subtitle: c.note) {
                        HStack(spacing: 10) {
                            if let text = c.text, let url = Bundle.main.resourceURL?.appendingPathComponent(text) {
                                Button("许可证全文") { NSWorkspace.shared.open(url) }
                                    .buttonStyle(.link)
                            }
                            Text(c.licence)
                                .foregroundStyle(Theme.tertiaryText)
                        }
                        .font(.system(size: FontSize.body))
                    }
                }
            }
        }
    }
}

private struct UpdateCheckControl: View {
    let updates: any UpdateSettings

    var body: some View {
        HStack(spacing: 8) {
            switch updates.status {
            case .idle:
                EmptyView()
            case .checking:
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("正在检查更新…")
            case .current:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                Text("已是最新版本")
            case .noUpdate:
                Text("暂无可用更新")
            case .updating:
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text("正在更新…")
            case .waiting:
                Text("已下载，退出播放后更新")
            case .ready:
                Text("已下载，退出应用时更新")
            case .failed(let reason):
                Image(systemName: "exclamationmark.circle").foregroundStyle(Theme.error)
                Text("更新失败").help(reason)
            }
            if updates.status == .checking {
                Button("取消") { updates.cancelCheck() }
            } else if updates.status != .updating && updates.status != .waiting {
                Button(updates.status == .ready ? "立即更新" : retry ? "重试" : "检查更新") { updates.check() }
                    .disabled(!updates.available)
            }
        }
        .font(.system(size: FontSize.body, weight: .medium))
        .foregroundStyle(Theme.secondaryText)
    }

    private var retry: Bool {
        if case .failed = updates.status { return true }
        return false
    }
}
