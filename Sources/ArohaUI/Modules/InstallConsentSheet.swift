import SwiftUI
import ArohaDesign
import ArohaPluginSDK

/// Asked before an unofficial module is installed, and before any update that reaches new sites, reads more or runs a program.
struct InstallConsentSheet: View {
    let consent: InstallConsent
    let confirm: () -> Void
    let close: () -> Void

    private var manifest: PluginManifest { consent.plugin.manifest }
    private var action: String { consent.isUpdate ? "更新" : "安装" }

    /// What it reads can leave this Mac. Names what the rows above don't list.
    private var warning: String? {
        let hosts = manifest.hosts ?? [], access = manifest.access ?? []
        guard !hosts.isEmpty, !access.isEmpty else { return nil }
        let data = access.compactMap { ["library": "你在追的作品", "history": "你的观看记录"][$0] }.joined(separator: "和")
        let sites = manifest.hostLabels(hosts).joined(separator: "、")
        return "能把\(consent.access.count == access.count ? "这些内容" : data)发到\(consent.hosts.count == hosts.count ? "上面的网站" : " \(sites)")"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(symbol: manifest.symbol, title: "\(action)「\(manifest.name)」", close: close)
            ArohaListBox {
                if let repo = consent.plugin.source?.repo, let url = moduleHomepageURL("https://github.com/\(repo)") {
                    row("仓库") {
                        Link(repo, destination: url).foregroundStyle(Theme.accent)
                    }
                    ArohaHairline()
                }
                if !consent.hosts.isEmpty || !consent.isUpdate {
                    row(consent.isUpdate ? "新增访问" : "可访问") {
                        list(consent.hosts.isEmpty ? ["不联网"] : manifest.hostLabels(consent.hosts))
                    }
                }
                if !consent.access.isEmpty {
                    if !consent.hosts.isEmpty || !consent.isUpdate { ArohaHairline() }
                    row(consent.isUpdate ? "新增读取" : "可读取") { list(manifest.accessLabels(consent.access)) }
                }
                if let service = consent.service {
                    if !consent.hosts.isEmpty || !consent.access.isEmpty || !consent.isUpdate { ArohaHairline() }
                    row(consent.isUpdate ? "新增运行" : "会运行") { list([manifest.serviceLabel(service)]) }
                }
            }
            if let warning {
                Text(warning)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if consent.plugin.source != nil {
                Text("非官方模块，Aroha 没有审核")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.tertiaryText)
            }
            HStack(spacing: 8) {
                Spacer()
                ArohaPill("取消", action: close)
                AccentPill(action, action: confirm).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.background)
        .tint(Theme.accent)
    }

    private func list(_ lines: [String]) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(lines, id: \.self) { Text($0).textSelection(.enabled) }
        }
        .foregroundStyle(Theme.onBackground)
    }

    private func row<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(Theme.tertiaryText).frame(width: 56, alignment: .leading)
            value().frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Filled capsule for the one main action of a card or sheet.
struct AccentPill: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 60, height: 26)
                .background(Theme.accent, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
