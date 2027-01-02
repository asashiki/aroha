import SwiftUI
import ArohaCore
import ArohaPages
import ArohaDesign

/// URL + user + password + optional display alias, kind auto-detected (or picked), signs in through `ServerManager`.
struct SignInForm: View {
    var onDone: (ServerAccount) -> Void

    enum KindChoice: String, CaseIterable, Identifiable {
        case auto, emby, jellyfin, plex
        var id: String { rawValue }
        var label: String {
            switch self {
            case .auto: "自动识别"
            case .emby: "Emby"
            case .jellyfin: "Jellyfin"
            case .plex: "Plex"
            }
        }
    }

    @State private var displayName = ""
    @State private var url = ""
    @State private var user = ""
    @State private var password = ""
    @State private var kind: KindChoice = .auto
    @State private var busy = false
    @State private var status: String?
    @State private var error: String?
    @State private var plexFlow = false
    @FocusState private var focus: Field?
    enum Field { case displayName, url, user, password }

    var body: some View {
        if plexFlow {
            PlexSignInView(onDone: {
                plexFlow = false
                if let a = ServerManager.shared.accounts.last { onDone(a) }
            }, onCancel: { plexFlow = false })
        } else {
            form
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("服务器类型", selection: $kind) {
                ForEach(KindChoice.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: .infinity)

            VStack(spacing: 0) {
                field("显示名称", "可选，留空使用服务器默认名称", text: $displayName, .displayName, next: .url)
                ArohaHairline()
                field("服务器地址", "https://media.example.com:8096", text: $url, .url, next: .user)
                ArohaHairline()
                field("用户名", "", text: $user, .user, next: .password)
                ArohaHairline()
                HStack {
                    Text("密码").frame(width: 82, alignment: .leading).foregroundStyle(Theme.secondaryText)
                    SecureField("", text: $password).textFieldStyle(.plain).focused($focus, equals: .password)
                        .onSubmit(signIn)
                }
                .padding(.horizontal, 12).frame(height: 38)
            }
            .font(.system(size: FontSize.text))
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.small, style: .continuous).strokeBorder(Theme.outline))

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let status {
                HStack(spacing: 6) { ProgressView().controlSize(.small); Text(status) }
                    .font(.callout).foregroundStyle(Theme.tertiaryText)
            }

            HStack {
                Button {
                    error = nil
                    plexFlow = true
                } label: {
                    Label("使用 Plex 登录", systemImage: "person.badge.key")
                }
                .disabled(busy)
                .help("在浏览器中登录 Plex 账号，然后选择服务器")
                Spacer()
                let canSubmit = !(busy || url.trimmingCharacters(in: .whitespaces).isEmpty || user.isEmpty)
                Button(action: signIn) {
                    if busy { ProgressView().controlSize(.small).tint(Theme.onAccent).frame(width: 40) } else { Text("登录").frame(width: 40) }
                }
                .buttonStyle(SettingsAccentButtonStyle())
                .keyboardShortcut(.defaultAction)
                .opacity(canSubmit ? 1 : 0.45)
                .disabled(!canSubmit)
            }
        }
        .onAppear { focus = .url }
    }

    private func field(_ title: String, _ prompt: String, text: Binding<String>, _ f: Field, next: Field) -> some View {
        HStack {
            Text(title).frame(width: 82, alignment: .leading).foregroundStyle(Theme.secondaryText)
            TextField(title, text: text, prompt: .example(prompt)).textFieldStyle(.plain).focused($focus, equals: f)
                .onSubmit { focus = next }
        }
        .padding(.horizontal, 12).frame(height: 38)
    }

    private func signIn() {
        guard !busy else { return }
        busy = true
        error = nil
        Task {
            defer { busy = false; status = nil }
            let address = ServerSignInHooks.normalised(url)
            var chosen: ServerKind
            switch kind {
            case .emby: chosen = .emby
            case .jellyfin: chosen = .jellyfin
            case .plex: chosen = .plex
            case .auto:
                status = "正在识别服务器…"
                guard let k = await ServerSignInHooks.detectKind(url: address) else {
                    error = "无法连接到 \(address)，或无法识别服务器类型。请检查地址，或手动选择类型。"
                    return
                }
                chosen = k
            }
            status = "正在登录 \(chosen.displayName)…"
            do {
                let alias = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                let account = try await ServerManager.shared.signIn(
                    kind: chosen,
                    url: address,
                    user: user,
                    password: password,
                    displayName: alias.isEmpty ? nil : alias
                )
                onDone(account)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

extension Text {
    /// What could stand in an empty field.
    @MainActor static func example(_ words: String) -> Text { Text(verbatim: words).foregroundStyle(Theme.tertiaryText) }
}

/// No server yet, on the first launches. Files and links open over it all the same.
struct WelcomeView: View {
    @State private var isOverSkip = false

    var body: some View {
        GeometryReader { space in
            ScrollView {
                VStack(spacing: 22) {
                    Spacer(minLength: 16)
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable().frame(width: 88, height: 88)
                    VStack(spacing: 6) {
                        Text("欢迎使用 Aroha").font(.largeTitle.weight(.bold)).foregroundStyle(Theme.onBackground)
                        Text("连接媒体服务器，或添加自己的文件夹。")
                            .font(.title3).foregroundStyle(Theme.tertiaryText)
                    }
                    AddSourceForm {
                        Task { await LibraryStore.shared.load(force: true) }
                    }
                    .frame(width: 420)
                    .padding(22)
                    .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: Radius.panel, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.panel, style: .continuous).strokeBorder(Theme.outline))
                    Spacer(minLength: 16)
                }
                // In the middle while there is room, scrolling when there isn't.
                .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
        }
        .overlay(alignment: .topTrailing) {
            Button { AppState.shared.enterWithoutServer() } label: {
                Text("跳过")
                    .font(.system(size: FontSize.text))
                    .foregroundStyle(isOverSkip ? Theme.onBackground : Theme.tertiaryText)
                    .padding(.horizontal, 10).frame(height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isOverSkip = $0 }
            .help("先进去看看，以后再添加")
            .padding(.trailing, 14)
        }
        .background(Theme.background)
    }
}

struct AddServerSheet: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("添加").font(.title2.weight(.semibold))
                Spacer()
                Button { dismiss() } label: { Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.tertiaryText) }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.cancelAction)
            }
            AddSourceForm {
                Task { await LibraryStore.shared.load(force: true) }
                AppState.shared.refresh()
                dismiss()
            }
        }
        .padding(22)
        .frame(width: 460)
        .background(Theme.background)
    }
}
