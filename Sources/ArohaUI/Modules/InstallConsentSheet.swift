import SwiftUI
import ArohaDesign
import ArohaPluginSDK

/// Asked before an unofficial module is installed, and before any update that reaches new sites.
struct InstallConsentSheet: View {
    let consent: InstallConsent
    let confirm: () -> Void
    let close: () -> Void

    private var manifest: PluginManifest { consent.plugin.manifest }
    private var action: String { consent.isUpdate ? "更新" : "安装" }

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
                row(consent.isUpdate ? "新增访问" : "可访问") {
                    let sites = manifest.hostLabels(consent.hosts)
                    VStack(alignment: .leading, spacing: 5) {
                        if sites.isEmpty { Text("不联网") }
                        ForEach(sites, id: \.self) { Text($0).textSelection(.enabled) }
                    }
                    .foregroundStyle(Theme.onBackground)
                }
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
