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
            let takedown = host.takedown(pluginId)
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
                                Text(takedown.map { "已下架：\($0.reason)" } ?? m.summary)
                                    .font(.system(size: 12))
                                    .foregroundStyle(Theme.tertiaryText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { isOn }, set: { host.setEnabled(pluginId, $0) }))
                                .toggleStyle(.switch)
                                .tint(Theme.accent)
                                .labelsHidden()
                                .disabled(busy || takedown != nil)
                        }
                        .padding(14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline))

                        let usesService = host.usesService(pluginId), folder = usesService && host.service.status.own
                        if folder { DownloadFolderRow(service: host.service) }
                        if let custom = host.configView(pluginId) {
                            custom.content()
                        } else if !m.config.isEmpty {
                            ConfigForm(manifest: m)
                        } else if !folder, m.requires?.contains("video.filters") != true {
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
            } message: { Text(host.usesService(pluginId) ? "下载的程序会一起删除，订阅和已经下载的番剧会保留。" : "插件文件会从磁盘删除。") }
        } else {
            VStack { Text("模块不存在"); Button("关闭", action: close) }.frame(width: 300, height: 160).tint(Theme.accent)
        }
    }
}

/// Where the module's program puts the shows.
private struct DownloadFolderRow: View {
    let service: AniRssService
    @State private var folder: URL

    init(service: AniRssService) {
        self.service = service
        _folder = State(initialValue: service.folder)
    }

    var body: some View {
        ArohaListBox {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("下载到").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.onBackground)
                    Text((folder.path as NSString).abbreviatingWithTildeInPath)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(folder.path)
                }
                Spacer(minLength: 8)
                ArohaPill("更改…", action: choose)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.message = "选择放番剧的文件夹，已经下载的会留在原处"
        panel.prompt = "选择"
        guard panel.runModal() == .OK, let url = panel.url, url != folder else { return }
        service.setFolder(url)
        folder = service.folder
    }
}

/// Auto-form from `ConfigField`s, backed by `PluginSettings`.
struct ConfigForm: View {
    let manifest: PluginManifest

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        let s = PluginSettings(pluginId: manifest.id)
        ArohaListBox {
            ForEach(Array(manifest.config.enumerated()), id: \.element.id) { i, f in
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
                if manifest.isAddress(f.key) {
                    AddressField(title: f.title, value: s.address(f.key)) { s.setAddress(f.key, $0) }
                } else {
                    TextField(f.defaultValue ?? "", text: Binding(get: { s.string(f.key) ?? "" }, set: { s.set(f.key, $0) }))
                        .textFieldStyle(.roundedBorder)
                }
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
            let v = clamp(s.double(f.key), f)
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
            let v = clamp(s.double(f.key), f)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    label(f)
                    Spacer()
                    Text(formatted(v, step: step ?? 0.1))
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
                ArohaSlider(value: Binding(get: { v }, set: { s.set(f.key, $0) }),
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

    /// Also applied on read: an older version may have stored a number `Int` cannot hold.
    private func clamp(_ v: Double, _ f: ConfigField) -> Double {
        min(max(v.isNaN ? 0 : v, f.min ?? -1e12, -1e12), f.max ?? 1e12, 1e12)
    }

    private func formatted(_ v: Double, step: Double) -> String {
        step >= 1 ? String(Int(v.rounded())) : String(format: "%.2f", v)
    }
}

/// The one server a module may reach at an address of the user's choosing. Saved when editing ends, so a script
/// never sees a half-typed address.
private struct AddressField: View {
    let title: String
    let value: String
    let save: (String) -> Void
    @State private var text: String
    @FocusState private var focused: Bool

    init(title: String, value: String, save: @escaping (String) -> Void) {
        self.title = title; self.value = value; self.save = save
        _text = State(initialValue: value)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("http://192.168.1.2:7789", text: $text)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(title)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { if !focused { commit() } }
                .onChange(of: value) { text = value }
            if isWrong, !focused {
                Text("这不是有效的地址").font(.system(size: 11.5)).foregroundStyle(Theme.error)
            }
        }
        .onDisappear {
            commit()
            // Closing the sheet takes the message above with it.
            if isWrong { PluginHost.shared.toast = "「\(title)」不是有效的地址，没有生效" }
        }
    }

    private var typed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isWrong: Bool { !typed.isEmpty && !PluginSettings.isAddress(typed) }

    private func commit() {
        if typed != value { save(typed) }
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
