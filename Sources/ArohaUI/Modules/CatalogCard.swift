import SwiftUI
import AppKit
import ArohaDesign
import ArohaPluginSDK

/// One directory entry. Installed state is read directly from the host so disabling,
/// replacing or uninstalling a script is reflected in both tabs without a relaunch.
struct CatalogCard: View {
    let plugin: CatalogPlugin
    let featured: Bool
    let onConfigure: () -> Void
    @State private var installError: String?
    @State private var confirmUninstall = false

    private var host: PluginHost { .shared }
    private var catalog: PluginCatalog { .shared }
    private var manifest: PluginManifest { plugin.manifest }

    var body: some View {
        let status = catalog.status(plugin)
        let busy = catalog.installing.contains(plugin.id)
        DiscoveryCard(manifest: manifest, featured: featured) {
            HStack(spacing: 7) {
                Text(metadata(status))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
                    .help(metadata(status))
                Spacer(minLength: 0)
                if busy {
                    ProgressView(status == .update ? "正在更新…" : "正在安装…")
                        .controlSize(.small)
                        .fixedSize()
                } else {
                    HStack(spacing: 7) { actions(status) }.fixedSize()
                }
            }
            if let installError {
                Text(installError)
                    .font(.callout)
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
        .onChange(of: plugin) { installError = nil }
        .confirmationDialog("卸载「\(manifest.name)」？", isPresented: $confirmUninstall) {
            Button("卸载", role: .destructive) {
                if host.uninstall(plugin.id) {
                    installError = nil
                    host.toast = "已卸载「\(manifest.name)」"
                } else {
                    host.toast = "卸载失败，请检查文件权限"
                }
            }
        } message: { Text("插件文件会从磁盘删除。") }
    }

    private func metadata(_ status: CatalogStatus) -> String {
        let version: String
        if status == .installed, let local = host.manifest(plugin.id) {
            return "已安装 v\(local.version)"
        } else if status == .update, let local = host.manifest(plugin.id) {
            return "v\(local.version) → v\(manifest.version)"
        } else {
            version = "v\(manifest.version)"
        }
        return [manifest.author ?? "", manifest.category, version].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func actions(_ status: CatalogStatus) -> some View {
        switch status {
        case .conflict:
            Text("已有同名模块").font(.callout).foregroundStyle(Theme.tertiaryText)
                .help("已安装同名的本地或内置模块，无法覆盖")
        case .unsupported:
            Text("版本不兼容").font(.callout).foregroundStyle(Theme.tertiaryText)
                .help("当前 Aroha 版本不支持此模块")
        case .available:
            installButton(updating: false)
        case .installed, .update:
            if status == .update {
                installButton(updating: true)
            } else {
                ArohaPill("配置", action: onConfigure)
            }
            Toggle("启用\(manifest.name)", isOn: Binding(
                get: { host.isEnabled(plugin.id) },
                set: { host.setEnabled(plugin.id, $0) }
            ))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            .help(host.isEnabled(plugin.id) ? "停用" : "启用")
            Menu {
                Button("配置…", action: onConfigure)
                if host.canUninstall(plugin.id) {
                    Button("卸载…", role: .destructive) { confirmUninstall = true }
                }
            } label: {
                Image(systemName: "ellipsis").frame(width: 20, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("管理\(manifest.name)")
        }
    }

    private func installButton(updating: Bool) -> some View {
        Button {
            installError = nil
            Task { @MainActor in
                guard !catalog.installing.contains(plugin.id) else { return }
                do {
                    try await catalog.install(plugin)
                    host.toast = (updating ? "已更新" : "已安装") + "「\(manifest.name)」"
                } catch {
                    installError = error.localizedDescription
                }
            }
        } label: {
            Text(installError == nil ? (updating ? "更新" : "安装") : "重试")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 60, height: 26)
                .background(Theme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(updating ? "更新到 v\(manifest.version)，保留启用状态" : "安装并启用\(manifest.name)")
    }
}
