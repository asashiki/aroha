import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign

enum ServerSignInHooks {
    /// Which kind of server answers at `url` (nil = could not tell).
    static func detectKind(url: String) async -> ServerKind? {
        await ServerDetection.detectKind(url: url)
    }

    static func normalised(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

/// Plex account sign-in: PIN → browser → poll → pick servers → add.
struct PlexSignInView: View {
    var onDone: () -> Void
    var onCancel: () -> Void

    enum Phase { case requesting, waiting(PlexPin), loadingServers, choose([ServerAccount], token: String), failed(String) }
    @State private var phase: Phase = .requesting
    @State private var chosen: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch phase {
            case .requesting:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在向 Plex 请求登录码…") }
            case .waiting(let pin):
                VStack(alignment: .leading, spacing: 10) {
                    Text("已在浏览器中打开 Plex 登录页。登录并允许 Aroha 后，这里会自动继续。")
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Text("登录码").foregroundStyle(Theme.tertiaryText)
                        Text(pin.code).font(.title3.monospaced().weight(.semibold)).textSelection(.enabled)
                        Spacer()
                        Button("重新打开浏览器") { NSWorkspace.shared.open(pin.authURL) }
                    }
                    HStack(spacing: 6) { ProgressView().controlSize(.small); Text("等待授权…").foregroundStyle(Theme.tertiaryText) }
                }
            case .loadingServers:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在查找你的 Plex 服务器…") }
            case .choose(let servers, let token):
                if servers.isEmpty {
                    Text("这个 Plex 账号下没有可以连接的服务器。").foregroundStyle(Theme.secondaryText)
                } else {
                    Text("选择要添加的服务器").font(.headline)
                    ArohaListBox {
                        ForEach(Array(servers.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { ArohaHairline() }
                            Toggle(isOn: Binding(get: { chosen.contains(s.id) }, set: { if $0 { chosen.insert(s.id) } else { chosen.remove(s.id) } })) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(s.name).font(.body.weight(.medium))
                                    Text(s.url).font(.caption).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                                }
                            }
                            .toggleStyle(.checkbox)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                        }
                    }
                    HStack {
                        Spacer()
                        Button {
                            do {
                                try PlexSignIn.add(servers.filter { chosen.contains($0.id) }, userToken: token)
                                onDone()
                            } catch { phase = .failed(error.localizedDescription) }
                        } label: {
                            Text("添加")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.onAccent)
                                .padding(.horizontal, 14)
                                .frame(height: 28)
                                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .opacity(chosen.isEmpty ? 0.45 : 1)
                        .disabled(chosen.isEmpty)
                    }
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                Button("重试") { Task { await run() } }
            }
            HStack {
                Button("返回", action: onCancel)
                Spacer()
            }
        }
        .task { await run() }
    }

    private func run() async {
        phase = .requesting
        do {
            let pin = try await PlexSignIn.requestPin()
            NSWorkspace.shared.open(pin.authURL)
            phase = .waiting(pin)
            let deadline = pin.expiresAt ?? Date().addingTimeInterval(600)
            var token: String?
            while token == nil, Date() < deadline {
                try await Task.sleep(for: .seconds(2))
                token = try await PlexSignIn.poll(pin)
            }
            guard let token else { phase = .failed("登录码已过期，请重试。"); return }
            phase = .loadingServers
            let servers = try await PlexSignIn.servers(token: token)
            chosen = Set(servers.map(\.id))
            phase = .choose(servers, token: token)
        } catch is CancellationError {
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }
}
