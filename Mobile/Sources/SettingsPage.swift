import ArohaCore
import ArohaDesign
import ArohaPages
import SwiftUI

struct SettingsPage: View {
    @Bindable private var shell = Shell.shared
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var playsNext = true
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipsIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipsCredits = false
    @AppStorage(DownloadsStore.cellularKey) private var usesCellular = false
    @State private var leaving: ServerAccount?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("首页") {
                    toggle("推荐流", "关掉后，首页只留栏目", $shell.showsFeed)
                    toggle("自动滑动", "每 6 秒换一部，碰到就停", $shell.feedMoves).disabled(!shell.showsFeed)
                    toggle("背景跟着剧照变色", nil, $shell.takesColor).disabled(!shell.showsFeed)
                }
                Section("播放") {
                    toggle("自动播放下一集", nil, $playsNext)
                    toggle("自动跳过片头", nil, $skipsIntro)
                    toggle("自动跳过片尾", nil, $skipsCredits)
                }
                Section("下载") {
                    toggle("使用蜂窝网络", "关掉后，只在 Wi-Fi 下载", $usesCellular)
                }
                if ThemeState.shared.skins.count > 1 {
                    Section("皮肤") {
                        ForEach(ThemeState.shared.skins) { skin in
                            Button { ThemeState.shared.choose(skin.id) } label: {
                                HStack(spacing: 14) {
                                    SkinPreview(skin: skin)
                                    Text(skin.name).foregroundStyle(Theme.onBackground)
                                    Spacer()
                                    if skin.id == ThemeState.shared.skin.id { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                                }
                            }
                        }
                    }
                }
                Section("服务器") {
                    ForEach(ServerManager.shared.accounts) { account in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(account.effectiveName).foregroundStyle(Theme.onBackground)
                            Text([account.kind.displayName, account.userName].compactMap { $0 }.joined(separator: " · "))
                                .font(.system(size: 13)).foregroundStyle(Theme.tertiaryText)
                        }
                        .swipeActions { Button("退出登录", role: .destructive) { leaving = account } }
                    }
                    NavigationLink("添加服务器") { SignInPage(isFirst: false).navigationTitle("添加服务器") }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .tint(Theme.accent)
            .navigationTitle("设置").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .confirmationDialog("退出 \(leaving?.effectiveName ?? "")？", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { account in
            Button("退出登录", role: .destructive) { ServerManager.shared.remove(account.id) }
        }
        .onChange(of: usesCellular) { _, isOn in
            let store = DownloadsStore.shared, stopped = store.suspendAll()
            store.allowsCellular = isOn
            Task {
                await stopped.value
                store.startQueued()
            }
        }
        .preferredColorScheme(.dark)
    }

    private func toggle(_ title: String, _ note: String?, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(Theme.onBackground)
                if let note { Text(note).font(.system(size: 13)).foregroundStyle(Theme.tertiaryText) }
            }
        }
        // The accent of the default skin is white, on which the knob of a switch can't be seen.
        .tint(Theme.success)
    }
}

/// Address, name and password of a server; for Plex its own page in the browser.
struct SignInPage: View {
    let isFirst: Bool

    private enum Choice: String, CaseIterable, Identifiable {
        case auto = "自动识别", emby = "Emby", jellyfin = "Jellyfin", plex = "Plex"
        var id: String { rawValue }
    }
    private enum Field { case address, user, password }

    @State private var choice = Choice.auto
    @State private var address = ""
    @State private var user = ""
    @State private var password = ""
    @State private var progress: String?
    @State private var problem: String?
    @State private var plex: Task<Void, Never>?
    @FocusState private var focus: Field?
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView { form }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background.ignoresSafeArea())
            .onDisappear { plex?.cancel() }
    }

    private var form: some View {
        VStack(spacing: 18) {
            if isFirst {
                VStack(spacing: 8) {
                    Text(verbatim: "Aroha").font(.system(size: 40, weight: .bold)).foregroundStyle(Theme.onBackground)
                    Text("登录媒体服务器").font(.system(size: 16)).foregroundStyle(Theme.tertiaryText)
                }
                .padding(.top, 60).padding(.bottom, 16)
            }
            Picker("服务器类型", selection: $choice) { ForEach(Choice.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
            if choice != .plex { fields }
            if let problem {
                Text(problem).font(.system(size: 14)).foregroundStyle(Theme.error).frame(maxWidth: .infinity, alignment: .leading)
            }
            submit
        }
        .padding(.horizontal, 24).padding(.vertical, 20)
        .frame(maxWidth: 480).frame(maxWidth: .infinity)
    }

    private var fields: some View {
        VStack(spacing: 0) {
            TextField("服务器地址", text: $address, prompt: prompt("服务器地址，如 https://example.com:8096"))
                .keyboardType(.URL).textContentType(.URL).focused($focus, equals: .address).submitLabel(.next).onSubmit { focus = .user }
                .field()
            ArohaHairline()
            TextField("用户名", text: $user, prompt: prompt("用户名"))
                .textContentType(.username).focused($focus, equals: .user).submitLabel(.next).onSubmit { focus = .password }
                .field()
            ArohaHairline()
            SecureField("密码", text: $password, prompt: prompt("密码"))
                .textContentType(.password).focused($focus, equals: .password).submitLabel(.go).onSubmit { signIn() }
                .field()
        }
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
    }

    private var submit: some View {
        Button { if choice == .plex { signInToPlex() } else { signIn() } } label: {
            HStack(spacing: 10) {
                if let progress {
                    ProgressView().tint(Theme.onAccent)
                    Text(progress)
                } else {
                    Text(choice == .plex ? "在浏览器里登录" : "登录")
                }
            }
            .font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.onAccent)
            .frame(maxWidth: .infinity).frame(height: 50).background(Theme.accent, in: Capsule())
        }
        .buttonStyle(PressStyle())
        .disabled(!isReady).opacity(isReady || progress != nil ? 1 : 0.45)
    }

    private func prompt(_ text: String) -> Text { Text(text).foregroundStyle(Theme.tertiaryText) }

    private var isReady: Bool {
        progress == nil && (choice == .plex || !(address.trimmingCharacters(in: .whitespaces).isEmpty || user.isEmpty))
    }

    private func signIn() {
        guard isReady else { return }
        focus = nil
        problem = nil
        progress = "正在连接"
        Task {
            defer { progress = nil }
            let url = ServerSignInHooks.normalised(address)
            let known: ServerKind? = switch choice {
            case .emby: .emby
            case .jellyfin: .jellyfin
            default: await ServerSignInHooks.detectKind(url: url)
            }
            guard let known else { return problem = "连不上 \(url)，检查一下地址，或在上面选好服务器类型" }
            progress = "正在登录"
            do {
                _ = try await ServerManager.shared.signIn(kind: known, url: url, user: user, password: password)
                done()
            } catch { problem = error.localizedDescription }
        }
    }

    private func signInToPlex() {
        problem = nil
        progress = "等你在浏览器里允许"
        plex = Task {
            defer { progress = nil }
            do {
                let pin = try await PlexSignIn.requestPin()
                openURL(pin.authURL)
                let end = pin.expiresAt ?? Date().addingTimeInterval(600)
                var token: String?
                while token == nil, Date() < end {
                    try await Task.sleep(for: .seconds(2))
                    // Requests fail while the browser is in front.
                    token = try? await PlexSignIn.poll(pin)
                }
                guard let token else { return problem = "等得太久了，请再登录一次" }
                progress = "正在查找服务器"
                let servers = try await PlexSignIn.servers(token: token)
                guard !servers.isEmpty else { return problem = "这个账号下没有能连接的服务器" }
                try PlexSignIn.add(servers, userToken: token)
                done()
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    private func done() {
        Task { await LibraryStore.shared.load(force: true) }
        if !isFirst { dismiss() }
    }
}

private extension View {
    func field() -> some View {
        font(.system(size: 16)).foregroundStyle(Theme.onBackground)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .padding(.horizontal, 16).frame(height: 52)
    }
}
