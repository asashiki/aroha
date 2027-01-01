import ArohaCore
import ArohaDesign
import ArohaPages
import SwiftUI

struct SettingsPage: View {
    @Bindable private var shell = Shell.shared
    @AppStorage(SettingKey.autoPlayNext.rawValue) private var playsNext = true
    @AppStorage(SettingKey.autoSkipIntro.rawValue) private var skipsIntro = false
    @AppStorage(SettingKey.autoSkipCredits.rawValue) private var skipsCredits = false
    @State private var leaving: ServerAccount?

    var body: some View {
        Page(title: "设置", needsServer: false) {
            // Side by side where both are wide enough to read.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 0) { look }
                    VStack(alignment: .leading, spacing: 0) { services }
                }
                .frame(minWidth: 660, idealWidth: 660, maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 0) {
                    look
                    services
                }
            }
            .padding(.horizontal, 20)
        }
        .confirmationDialog("退出 \(leaving?.effectiveName ?? "")？", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible, presenting: leaving) { account in
            Button("退出登录", role: .destructive) { ServerManager.shared.remove(account.id) }
        }
    }

    @ViewBuilder private var look: some View {
        OptionHeading("首页")
        OptionBox {
            OptionToggle(title: "推荐流", note: "关掉后，首页只留栏目", isOn: $shell.showsFeed)
            OptionLine()
            Group {
                OptionToggle(title: "自动滑动", note: "每 6 秒换一部，碰到就停", isOn: $shell.feedMoves)
                OptionLine()
                OptionToggle(title: "背景跟着剧照变色", isOn: $shell.takesColor)
            }
            .disabled(!shell.showsFeed).opacity(shell.showsFeed ? 1 : 0.35)
        }
        OptionHeading("播放")
        OptionBox {
            OptionToggle(title: "自动播放下一集", isOn: $playsNext)
            OptionLine()
            OptionToggle(title: "自动跳过片头", isOn: $skipsIntro)
            OptionLine()
            OptionToggle(title: "自动跳过片尾", isOn: $skipsCredits)
        }
        if ThemeState.shared.skins.count > 1 { skins }
    }

    @ViewBuilder private var services: some View {
        OptionHeading("AI 服务")
        OptionBox {
            OptionButton(title: AIService.Use.chat.title, note: "翻译字幕和弹幕", leads: true) { shell.open(.service(.chat)) }
            OptionLine()
            OptionButton(title: AIService.Use.speech.title, note: "把对白识别成字幕", leads: true) { shell.open(.service(.speech)) }
        }
        OptionHeading("片源")
        OptionBox {
            ForEach(ServerManager.shared.accounts) { account in
                OptionButton(title: account.effectiveName, note: [account.kind.displayName, account.userName].compactMap { $0 }.joined(separator: " · "),
                             value: "退出登录") { leaving = account }
                OptionLine()
            }
            OptionButton(title: "添加服务器", leads: true) { shell.addsServer = true }
            OptionLine()
            OptionButton(title: "打开视频文件", leads: true) { shell.picksFile = true }
        }
    }

    @ViewBuilder private var skins: some View {
        OptionHeading("皮肤")
        OptionBox {
            ForEach(ThemeState.shared.skins) { skin in
                if skin.id != ThemeState.shared.skins.first?.id { OptionLine() }
                HStack(spacing: 14) {
                    SkinPreview(skin: skin)
                    OptionButton(title: skin.name, isChosen: skin.id == ThemeState.shared.skin.id) { ThemeState.shared.choose(skin.id) }
                }
                .padding(.leading, 14)
            }
        }
    }
}

/// Address, name and password of a server; for Plex its own page in the browser.
struct SignInPage: View {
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
            .navigationTitle("添加服务器").navigationBarTitleDisplayMode(.inline)
            .onDisappear { plex?.cancel() }
    }

    private var form: some View {
        VStack(spacing: 18) {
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
            SecretField("密码", text: $password, prompt: prompt("密码"))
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
        dismiss()
    }
}

private extension View {
    func field() -> some View {
        font(.system(size: 16)).foregroundStyle(Theme.onBackground)
            .autocorrectionDisabled().textInputAutocapitalization(.never)
            .padding(.horizontal, 16).frame(height: 52)
    }
}
