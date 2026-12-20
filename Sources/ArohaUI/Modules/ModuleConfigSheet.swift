import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

/// A module's sheet: enable switch, then its own config view or a form built from `manifest.config`.
struct ModuleConfigSheet: View {
    let pluginId: String
    let catalog: PluginCatalog
    let close: () -> Void
    @State private var confirmUninstall = false
    @State private var uninstallFailed = false

    var body: some View {
        let _ = ThemeState.shared.accent
        let host = PluginHost.shared
        let busy = catalog.installing.contains(pluginId)
        if let m = host.manifest(pluginId) {
            let isOn = host.isEnabled(pluginId)
            VStack(spacing: 0) {
                SheetHeader(
                    symbol: m.symbol,
                    title: m.name,
                    homepageURL: m.homepageURL,
                    close: close
                )
                .padding(20)
                Rectangle().fill(Theme.divider).frame(height: 1)
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text("启用\(m.name)").font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.onBackground)
                                if m.kind == .script {
                                    Text("v\(m.version)").font(.caption.monospacedDigit()).foregroundStyle(Theme.tertiaryText)
                                }
                                Text(m.summary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.tertiaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { isOn }, set: { host.setEnabled(pluginId, $0) }))
                                .toggleStyle(.switch)
                                .tint(Theme.accent)
                                .labelsHidden()
                                .disabled(busy)
                        }
                        .padding(14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline))

                        if let custom = host.configView(pluginId) {
                            custom.content()
                        } else if !m.config.isEmpty {
                            ConfigForm(pluginId: pluginId, fields: m.config)
                        } else if m.requires?.contains("video.filters") != true {
                            Text("此模块没有可配置的选项。")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.tertiaryText)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 4)
                        }

                        let filters = host.videoFilters.filter { $0.pluginId == pluginId }
                        if !filters.isEmpty {
                            ArohaListBox {
                                ForEach(filters) { filter in
                                    if filter.id != filters.first?.id { ArohaHairline() }
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(filter.title).font(.system(size: 13, weight: .medium))
                                        Text(filter.note).font(.system(size: 12)).foregroundStyle(Theme.secondaryText)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(14)
                                }
                            }
                            if let quality = host.manifest("aroha.quality"), !host.isEnabled(quality.id) {
                                Button("启用「\(quality.name)」以使用滤镜") { host.setEnabled(quality.id, true) }
                            }
                        }

                        if host.canUninstall(pluginId) {
                            HStack {
                                if uninstallFailed {
                                    Text("卸载失败，请检查文件权限").font(.callout).foregroundStyle(Theme.error)
                                }
                                Spacer()
                                Button(role: .destructive) { confirmUninstall = true } label: { Label("卸载此插件", systemImage: "trash") }
                                    .disabled(busy)
                            }
                        }
                    }
                    .padding(20)
                }
            }
            .frame(width: 520, height: 520)
            .background(Theme.background)
            .tint(Theme.accent)
            .confirmationDialog("卸载「\(m.name)」？", isPresented: $confirmUninstall) {
                Button("卸载", role: .destructive) {
                    guard host.uninstall(pluginId) else {
                        uninstallFailed = true
                        return
                    }
                    host.toast = "已卸载「\(m.name)」"
                    close()
                }
            } message: { Text("插件文件会从磁盘删除。") }
        } else {
            VStack { Text("模块不存在"); Button("关闭", action: close) }.frame(width: 300, height: 160).tint(Theme.accent)
        }
    }
}

/// Auto-form from `ConfigField`s, backed by `PluginSettings`.
struct ConfigForm: View {
    let pluginId: String
    let fields: [ConfigField]

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        let s = PluginSettings(pluginId: pluginId)
        ArohaListBox {
            ForEach(Array(fields.enumerated()), id: \.element.id) { i, f in
                if i > 0 { ArohaHairline() }
                row(f, s)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
            }
        }
        .tint(Theme.accent)
    }

    @ViewBuilder private func row(_ f: ConfigField, _ s: PluginSettings) -> some View {
        switch f.type {
        case .toggle:
            HStack(alignment: .top) {
                label(f)
                Spacer()
                Toggle("", isOn: Binding(get: { s.bool(f.key) }, set: { s.set(f.key, $0) }))
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .labelsHidden()
                    .controlSize(.small)
            }
        case .text:
            VStack(alignment: .leading, spacing: 6) {
                label(f)
                TextField(f.defaultValue ?? "", text: Binding(get: { s.string(f.key) ?? "" }, set: { s.set(f.key, $0) }))
                    .textFieldStyle(.roundedBorder)
            }
        case .secret:
            VStack(alignment: .leading, spacing: 6) {
                label(f)
                SecretField(placeholder: s.secret(f.key) == nil ? "未设置" : "已保存（输入以替换）") { value in
                    s.setSecret(f.key, value.isEmpty ? nil : value)
                    PluginHost.shared.toast = value.isEmpty ? "已清除" : "已保存"
                }
            }
        case .number:
            let step = f.step ?? 1
            let v = s.double(f.key)
            HStack {
                label(f)
                Spacer()
                Text(formatted(v, step: step)).font(.callout.monospacedDigit()).foregroundStyle(Theme.secondaryText)
                Stepper("", value: Binding(get: { v }, set: { s.set(f.key, clamp($0, f)) }), step: step).labelsHidden()
            }
        case .choice:
            HStack {
                label(f)
                Spacer()
                Picker("", selection: Binding(get: { s.string(f.key) ?? f.options?.first?.value ?? "" }, set: { s.set(f.key, $0) })) {
                    ForEach(f.options ?? [], id: \.value) { Text($0.label).tag($0.value) }
                }
                .labelsHidden()
                .fixedSize()
            }
        case .slider:
            let step = f.step
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    label(f)
                    Spacer()
                    Text(formatted(s.double(f.key), step: step ?? 0.1))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                ArohaSlider(value: Binding(get: { s.double(f.key) }, set: { s.set(f.key, $0) }),
                            in: (f.min ?? 0)...(f.max ?? 1), step: step)
            }
        }
    }

    private func label(_ f: ConfigField) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(f.title).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.onBackground)
            if let h = f.help {
                Text(h).font(.system(size: 11.5)).foregroundStyle(Theme.tertiaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func clamp(_ v: Double, _ f: ConfigField) -> Double {
        min(max(v, f.min ?? -.greatestFiniteMagnitude), f.max ?? .greatestFiniteMagnitude)
    }

    private func formatted(_ v: Double, step: Double) -> String {
        step >= 1 ? String(Int(v.rounded())) : String(format: "%.2f", v)
    }
}

/// Secret input that never shows the stored value; saves on Return / 保存.
private struct SecretField: View {
    let placeholder: String
    let save: (String) -> Void
    @State private var text = ""
    var body: some View {
        HStack {
            SecureField(placeholder, text: $text).textFieldStyle(.roundedBorder).onSubmit { save(text); text = "" }
            Button("保存") { save(text); text = "" }.disabled(text.isEmpty)
            Button("清除") { save("") }
        }
    }
}
