import ArohaCore
import ArohaDesign
import ArohaPages
import ArohaPlayer
import ArohaPluginSDK
import SwiftUI

// Modules that were installed: where they come from, their pages and their options.

// MARK: - To install

/// Below the modules that are there: those that can be had.
struct ModuleStore: View {
    private var catalog: PluginCatalog { .shared }
    /// When the lists were last asked for.
    private static var asked = Date.distantPast

    var body: some View {
        let official = offered(catalog.plugins), others = offered(catalog.community)
        VStack(alignment: .leading, spacing: 0) {
            if !official.isEmpty { list("可以安装", official) }
            if !others.isEmpty { list("其他人做的", others) }
            if catalog.plugins.isEmpty {
                if catalog.isLoading {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 26)
                } else if let error = catalog.error {
                    OptionHeading("可以安装")
                    OptionBox { OptionButton(title: "重试", note: error) { Task { await catalog.refresh() } } }
                }
            }
        }
        .task {
            guard Date().timeIntervalSince(Self.asked) > 600 || catalog.plugins.isEmpty else { return }
            Self.asked = Date()
            await catalog.refresh()
            await catalog.updateInstalled()
        }
    }

    private func offered(_ plugins: [CatalogPlugin]) -> [CatalogPlugin] { plugins.filter { [.available, .unsupported].contains(catalog.status($0)) } }

    @ViewBuilder private func list(_ title: String, _ plugins: [CatalogPlugin]) -> some View {
        OptionHeading(title)
        OptionBox {
            ForEach(plugins) { plugin in
                if plugin.id != plugins.first?.id { OptionLine() }
                row(plugin)
            }
        }
    }

    private func row(_ plugin: CatalogPlugin) -> some View {
        let reason = catalog.unsupportedReason(plugin)
        return HStack(spacing: 10) {
            Button { Shell.shared.open(.install(plugin)) } label: {
                HStack(spacing: 13) {
                    Mark(.system(plugin.manifest.symbol), size: 22).foregroundStyle(Theme.Panel.text)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(plugin.manifest.name).font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.Panel.text)
                        Text(reason ?? plugin.manifest.summary).font(.system(size: 12.5)).foregroundStyle(Theme.tertiaryText)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if reason == nil {
                InstallButton(plugin: plugin) {
                    // What it may do has to be seen first.
                    if catalog.consent(for: plugin) != nil { Shell.shared.open(.install(plugin)) } else { Shell.shared.install(plugin) }
                }
            }
        }
        .padding(.horizontal, 14).frame(height: 62)
    }
}

private struct InstallButton: View {
    let plugin: CatalogPlugin
    var isWide = false
    let action: () -> Void

    var body: some View {
        let isBusy = PluginCatalog.shared.installing.contains(plugin.id)
        Button(action: action) {
            Text("安装").font(.system(size: isWide ? 16 : 14, weight: .semibold)).opacity(isBusy ? 0 : 1)
                .overlay { if isBusy { ProgressView().controlSize(.small).tint(isWide ? Theme.onAccent : Theme.Panel.text) } }
                .foregroundStyle(isWide ? Theme.onAccent : Theme.Panel.text)
                .frame(maxWidth: isWide ? .infinity : 58).frame(height: isWide ? 48 : 32)
                .background(isWide ? Theme.accent : Theme.Panel.ink.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(PressStyle(scale: 0.94)).disabled(isBusy).accessibilityLabel("安装\(plugin.manifest.name)")
    }
}

extension Shell {
    func install(_ plugin: CatalogPlugin, consent: InstallConsent? = nil) {
        Task {
            do {
                try await PluginCatalog.shared.install(plugin, consent: consent)
                if panel == .install(plugin) { closePanel() }
                message = "「\(plugin.manifest.name)」装好了"
            } catch {
                message = "没装上：\(error.localizedDescription)"
            }
        }
    }
}

/// What a module is and what it may do, before it is installed.
struct InstallOptions: View {
    let plugin: CatalogPlugin
    private var manifest: PluginManifest { plugin.manifest }

    private var facts: [(title: String, lines: [String])] {
        var facts: [(String, [String])] = []
        if let source = plugin.source { facts.append(("来自", ["github.com/" + source.repo])) }
        let hosts = manifest.hosts ?? [], access = manifest.access ?? []
        if manifest.ai == nil || !hosts.isEmpty { facts.append(("联网", hosts.isEmpty ? ["不联网"] : manifest.hostLabels(hosts))) }
        if manifest.ai != nil { facts.append(("会使用", ["设置里的 AI 服务，可能产生费用"])) }
        if !access.isEmpty { facts.append(("读取", manifest.accessLabels(access))) }
        return facts
    }

    var body: some View {
        let catalog = PluginCatalog.shared, reason = catalog.unsupportedReason(plugin), facts = facts
        VStack(alignment: .leading, spacing: 12) {
            Text(manifest.summary).font(.system(size: 14)).foregroundStyle(Theme.secondaryText).padding(.horizontal, 6)
            if !facts.isEmpty {
                OptionBox {
                    ForEach(facts, id: \.title) { fact in
                        if fact.title != facts.first?.title { OptionLine() }
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(fact.title).foregroundStyle(Theme.tertiaryText).frame(width: 52, alignment: .leading)
                            Text(fact.lines.joined(separator: "\n")).foregroundStyle(Theme.Panel.text).lineSpacing(4)
                            Spacer(minLength: 0)
                        }
                        .font(.system(size: 14)).padding(.horizontal, 14).padding(.vertical, 12).accessibilityElement(children: .combine)
                    }
                }
            }
            if plugin.source != nil {
                Text("非官方模块，Aroha 没有审核").font(.system(size: 13)).foregroundStyle(Theme.tertiaryText).padding(.horizontal, 6)
            }
            if let reason {
                Text(reason).font(.system(size: 14)).foregroundStyle(Theme.warning).padding(.horizontal, 6)
            } else {
                InstallButton(plugin: plugin, isWide: true) { Shell.shared.install(plugin, consent: catalog.consent(for: plugin)) }.padding(.top, 4)
            }
        }
    }
}

// MARK: - Pages

/// The page of an installed module, drawn from what its script describes.
struct ScriptModulePage: View {
    let id: String
    @State private var chosen: String?
    @Environment(\.isCovered) private var isCovered

    var body: some View {
        let pages = PluginHost.shared.sidebarPages.filter { $0.pluginId == id }, page = pages.first { $0.id == chosen } ?? pages.first
        VStack(alignment: .leading, spacing: 0) {
            PageTitle(title: PhoneModules.Module.script(id).title).padding(.trailing, 50)
            if pages.count > 1 {
                ArohaSegmentedPicker(options: pages.map { ($0.id, $0.title) }, selection: Binding(get: { page?.id ?? "" }, set: { chosen = $0 }))
                    .padding(.horizontal, 20).padding(.bottom, 6)
            }
            if let page {
                page.content()
                    // The bottom bar lies over the end of the page.
                    .safeAreaInset(edge: .bottom) { Color.clear.frame(height: 76) }
                    .environment(\.pageScrolled) { Shell.shared.scrolled(to: $0) }
                    .environment(\.pageCovered, isCovered || !Shell.shared.path.isEmpty)
            } else {
                // Just after the start of the app, or a script that failed.
                LoadingStateView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .scrollIndicators(.hidden)
        .background(PageBackground().ignoresSafeArea())
        .overlay(alignment: .topTrailing) {
            RoundButton(.more, "选项") { Shell.shared.open(.module(.script(id))) }.padding(.trailing, 14).padding(.top, 6)
        }
    }
}

// MARK: - Options

/// What a module offers in the player, then its settings.
struct ScriptOptions: View {
    let id: String
    let isInPlayer: Bool

    var body: some View {
        let host = PluginHost.shared
        if isInPlayer {
            ForEach(host.subtitlePanels.filter { $0.pluginId == id }) { $0.content() }
            let buttons = host.playerControls.filter { $0.pluginId == id }, entries = host.playerMenu.filter { $0.pluginId == id }.compactMap { $0.make(.shared) }
            if !buttons.isEmpty {
                HStack(spacing: 8) { ForEach(buttons) { $0.content(.shared).frame(maxWidth: .infinity) } }
                    .environment(\.playerControlStyle, .tile)
                    .background(Theme.Panel.ink.opacity(0.07), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
            }
            if !entries.isEmpty { OptionBox { MenuRows(items: entries) } }
        }
        if let manifest = host.manifest(id), !manifest.config.isEmpty { ConfigRows(manifest: manifest) }
    }
}

/// A module's entries of the player's menu.
private struct MenuRows: View {
    let items: [PluginMenuItem]

    var body: some View {
        ForEach(items) { item in
            switch item.kind {
            case .divider: OptionLine()
            case .action(let run): OptionButton(title: item.title, action: run).disabled(item.disabled)
            case .toggle(let isOn, let set): OptionToggle(title: item.title, isOn: Binding(get: { isOn() }, set: { set($0) })).disabled(item.disabled)
            case .picker(let options, let selected, let select):
                OptionMenu(title: item.title, choices: options.map { ($0.0, $0.1) }, chosen: Binding(get: { selected() ?? "" }, set: { select($0) })).disabled(item.disabled)
            case .submenu(let inner): AnyView(MenuRows(items: inner))
            }
        }
    }
}

/// One of many, or of some with long names.
struct OptionMenu: View {
    let title: String
    var note: String?
    let choices: [(value: String, name: String)]
    @Binding var chosen: String

    var body: some View {
        HStack(spacing: 10) {
            OptionTitle(title: title, note: note)
            Menu {
                Picker(title, selection: $chosen) { ForEach(choices, id: \.value) { Text($0.name).tag($0.value) } }
            } label: {
                HStack(spacing: 5) {
                    Text(choices.first { $0.value == chosen }?.name ?? "").lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .font(.system(size: 15)).foregroundStyle(Theme.secondaryText).frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 52)
    }
}

/// The settings that the manifest lists.
private struct ConfigRows: View {
    let manifest: PluginManifest

    var body: some View {
        let settings = PluginSettings(pluginId: manifest.id)
        OptionBox {
            ForEach(manifest.config) { field in
                if field.id != manifest.config.first?.id { OptionLine() }
                row(field, settings)
            }
        }
    }

    @ViewBuilder private func row(_ field: ConfigField, _ settings: PluginSettings) -> some View {
        switch field.type {
        case .toggle:
            OptionToggle(title: field.title, note: field.help, isOn: Binding(get: { settings.bool(field.key) }, set: { settings.set(field.key, $0) }))
        case .choice:
            let choices = (field.options ?? []).map { (value: $0.value, name: $0.label) }
            let chosen = Binding(get: { settings.string(field.key) ?? choices.first?.value ?? "" }, set: { settings.set(field.key, $0) })
            if choices.count < 5, choices.map(\.name.count).reduce(0, +) <= 14 {
                OptionPick(title: field.title, note: field.help, choices: choices, chosen: chosen)
            } else {
                OptionMenu(title: field.title, note: field.help, choices: choices, chosen: chosen)
            }
        case .number:
            let value = field.clamped(settings.double(field.key))
            HStack(spacing: 12) {
                OptionTitle(title: field.title, note: field.help)
                Text(field.text(value, step: 1)).font(.system(size: 15)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                Stepper(field.title, value: Binding(get: { value }, set: { settings.set(field.key, field.clamped($0)) }), step: field.step ?? 1).labelsHidden()
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
        case .slider:
            let value = field.clamped(settings.double(field.key)), range = (field.min ?? 0)...max(field.max ?? 1, field.min ?? 0)
            VStack(spacing: 6) {
                HStack {
                    OptionTitle(title: field.title, note: field.help)
                    Text(field.text(value, step: 0.1)).font(.system(size: 15)).monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
                ArohaSlider(value: Binding(get: { value }, set: { settings.set(field.key, $0) }), in: range, step: field.step)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
        case .text:
            let isAddress = manifest.isAddress(field.key)
            TypedRow(title: field.title, note: field.help, hint: isAddress ? "http://192.168.1.2:7789" : field.defaultValue ?? "",
                     kept: isAddress ? settings.address(field.key) : settings.string(field.key) ?? "") {
                guard isAddress else { return settings.set(field.key, $0) }
                settings.setAddress(field.key, $0)
                if !$0.isEmpty, !PluginSettings.isAddress($0) { Shell.shared.message = "「\(field.title)」不是有效的地址，没有生效" }
            }
        case .secret:
            let isKept = settings.secret(field.key) != nil
            TypedRow(title: field.title, note: field.help, hint: isKept ? "已保存，输入新的来替换" : "没有填写", kept: "", isSecret: true) {
                if !$0.isEmpty { settings.setSecret(field.key, $0) }
            }
            if isKept {
                OptionLine()
                OptionButton(title: "清除\(field.title)") { settings.setSecret(field.key, nil) }
            }
        }
    }
}

/// Saved when the keyboard goes, so that nothing works with half of it.
struct TypedRow: View {
    let title: String
    var note: String?
    let hint: String
    /// What is stored. A secret is never shown.
    let kept: String
    var isSecret = false
    let save: (String) -> Void
    @State private var text = ""
    @FocusState private var isTyping: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OptionTitle(title: title, note: note)
            Group {
                let prompt = Text(hint).foregroundStyle(Theme.tertiaryText)
                if isSecret { SecureField(title, text: $text, prompt: prompt) } else { TextField(title, text: $text, prompt: prompt) }
            }
            .font(.system(size: 15)).foregroundStyle(Theme.Panel.text).textInputAutocapitalization(.never).autocorrectionDisabled()
            .submitLabel(.done).focused($isTyping)
            .padding(.horizontal, 12).frame(height: 42)
            .background(Theme.Panel.ink.opacity(0.09), in: RoundedRectangle(cornerRadius: Radius.small, style: .continuous))
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .onChange(of: kept, initial: true) { if !isTyping { text = kept } }
        .onChange(of: isTyping) { if !isTyping { keep() } }
        .onDisappear(perform: keep)
    }

    private func keep() {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed != kept else { return }
        save(typed)
        if isSecret { text = "" }
    }
}

/// Removes an installed module, after asking once more in the same place.
struct ScriptRemoval: View {
    let id: String
    @State private var isAsking = false

    var body: some View {
        OptionBox {
            Button(role: .destructive) { isAsking = true } label: {
                Text("卸载").font(.system(size: 16)).foregroundStyle(Theme.error).frame(maxWidth: .infinity).frame(height: 50).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .confirmationDialog("卸载「\(PhoneModules.Module.script(id).title)」？", isPresented: $isAsking, titleVisibility: .visible) {
            Button("卸载", role: .destructive) { Shell.shared.remove(script: id) }
        }
    }
}

extension Shell {
    fileprivate func remove(script id: String) {
        let module = PhoneModules.Module.script(id), title = module.title
        // Leaves its page, if that is the one behind.
        set(module, on: false)
        guard PluginHost.shared.uninstall(id) else { return message = "没能卸载，请再试一次" }
        if isPanelAlone { close() } else { closePanel() }
        message = "「\(title)」卸载了"
    }
}
