import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

/// 模块 — v1's modules centre: 已安装 (plugin cards with on/off, click to configure) and 发现 (planned modules).
struct ModulesPage: View {
    @State private var tab = 0
    @State private var searchText = ""
    @State private var category = "全部"
    @State private var configuring: String?
    @State private var inspecting: PluginManifest?

    private static let columns = [GridItem(.adaptive(minimum: 268, maximum: 380), spacing: 12, alignment: .top)]

    var body: some View {
        let host = PluginHost.shared
        let _ = host.settingsVersion
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let source: [PluginManifest] = tab == 0 ? host.entries.map(\.manifest) : host.planned
        let categories = ["全部"] + Array(Set(source.map(\.category))).sorted()
        let shown = source.filter { m in
            if category != "全部" && m.category != category { return false }
            guard !query.isEmpty else { return true }
            return "\(m.name) \(m.summary) \(m.category)".lowercased().contains(query)
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .center, spacing: 14) {
                    Text("模块").font(.title.weight(.bold)).foregroundStyle(Theme.onBackground)
                    ArohaSegments(items: ["已安装 · \(host.entries.count)", "发现"], selection: $tab)
                    Spacer(minLength: 12)
                    if tab == 0 {
                        ArohaPill("安装本地插件…", symbol: "plus") { installLocal() }
                    }
                    ArohaSearchField("搜索模块…", text: $searchText)
                }
                if categories.count > 2 {
                    HStack(spacing: 6) {
                        ForEach(categories, id: \.self) { c in
                            ArohaChip(c, selected: category == c) { category = c }
                        }
                        Spacer()
                    }
                }
                if shown.isEmpty {
                    emptyState(tab == 0 && source.isEmpty && query.isEmpty)
                } else {
                    LazyVGrid(columns: Self.columns, spacing: 12) {
                        ForEach(shown) { m in
                            if tab == 0 {
                                ModuleCard(manifest: m) { configuring = m.id }
                            } else {
                                PlannedCard(manifest: m) { inspecting = m }
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: 1120, alignment: .leading)
            .padding(.horizontal, 28)
            .padding(.vertical, 24)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Theme.background)
        .navigationTitle("模块")
        .onChange(of: tab) { category = "全部" }
        .sheet(item: Binding(get: { configuring.map(IdBox.init) }, set: { configuring = $0?.id })) { box in
            ModuleConfigSheet(pluginId: box.id) { configuring = nil }
        }
        .sheet(item: $inspecting) { m in
            PlannedDetailSheet(manifest: m) { inspecting = nil }
        }
    }

    private func emptyState(_ none: Bool) -> some View {
        VStack(spacing: 8) {
            Text(none ? (tab == 0 ? "还没有安装任何模块" : "暂时没有新的模块") : "没有找到匹配「\(searchText)」的模块")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.tertiaryText)
            if !none { ArohaPill("清除搜索") { searchText = ""; category = "全部" } }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 44)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }

    private func installLocal() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        panel.allowsMultipleSelection = false
        panel.message = "选择一个 .arohaplugin 插件文件夹"
        panel.prompt = "安装"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard url.pathExtension == "arohaplugin" else {
            PluginHost.shared.toast = "请选择 .arohaplugin 插件文件夹"
            return
        }
        do {
            let m = try ScriptPlugins.install(from: url)
            PluginHost.shared.toast = "已安装「\(m.name)」"
            tab = 0
        } catch {
            PluginHost.shared.toast = "安装失败：\(error.localizedDescription)"
        }
    }
}

private struct IdBox: Identifiable { let id: String }

struct ModuleCard: View {
    let manifest: PluginManifest
    let onConfigure: () -> Void
    @State private var hovering = false

    var body: some View {
        let host = PluginHost.shared
        let isOn = host.isEnabled(manifest.id)
        let tint = Color(hex: manifest.tint)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isOn ? tint : Theme.tertiaryText)
                    .frame(width: 36, height: 36)
                    .background((isOn ? tint.opacity(0.14) : Theme.onBackground.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(manifest.name).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.onBackground).lineLimit(1)
                    Text(subtitle).font(.system(size: 11)).foregroundStyle(Theme.tertiaryText).lineLimit(1)
                }
                Spacer(minLength: 6)
                Toggle("", isOn: Binding(get: { isOn }, set: { host.setEnabled(manifest.id, $0) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            Text(manifest.summary)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2, reservesSpace: true)
            HStack {
                Text(isOn ? (host.isActive(manifest.id) ? "已启用" : "正在启用…") : "已关闭")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(isOn ? Theme.onBackground : Theme.tertiaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.onBackground.opacity(isOn ? 0.07 : 0.04), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Spacer()
                ArohaPill("配置", action: onConfigure)
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(hovering ? Theme.onBackground.opacity(0.22) : Theme.outline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: onConfigure)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }

    private var subtitle: String {
        let kind = manifest.kind == .builtin ? "内置" : "脚本插件"
        return [kind, manifest.category, "v\(manifest.version)"].joined(separator: " · ")
    }
}

struct PlannedCard: View {
    let manifest: PluginManifest
    let onOpen: () -> Void
    @State private var hovering = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .frame(width: 36, height: 36)
                    .background(Theme.onBackground.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(manifest.name).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Text(manifest.category).font(.system(size: 11)).foregroundStyle(Theme.tertiaryText)
                }
                Spacer()
            }
            Text(manifest.summary).font(.system(size: 12)).lineSpacing(2).foregroundStyle(Theme.tertiaryText)
                .lineLimit(2, reservesSpace: true)
            HStack {
                Text("即将推出")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Theme.onBackground.opacity(0.05), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Spacer()
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(hovering ? Theme.onBackground.opacity(0.22) : Theme.outline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
    }
}

struct PlannedDetailSheet: View {
    let manifest: PluginManifest
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(symbol: manifest.symbol, tint: nil, title: manifest.name, subtitle: "\(manifest.category) · 即将推出", close: close)
            Text(manifest.summary)
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline))
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(width: 460, height: 300)
        .background(Theme.background)
    }
}

struct SheetHeader: View {
    let symbol: String
    let tint: Color?
    let title: String
    let subtitle: String
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(tint ?? Theme.onBackground)
                .frame(width: 34, height: 34)
                .background((tint ?? Theme.onBackground).opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
            }
            Spacer()
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.tertiaryText)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }
}
