import SwiftUI
import AppKit
import UniformTypeIdentifiers
import ArohaCore
import ArohaDesign
import ArohaPluginSDK

private func moduleHomepageURL(_ raw: String?) -> URL? {
    guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
          !trimmed.isEmpty,
          let url = URL(string: trimmed),
          let scheme = url.scheme?.lowercased(),
          scheme == "https" || scheme == "http" else { return nil }
    return url
}

/// 模块 — Magpie-inspired uniform modules grid: 已安装 (monochrome cards with warm-gold switch) and 发现 (roadmap).
struct ModulesPage: View {
    @State private var tab = 0
    @State private var searchText = ""
    @State private var category = "全部"
    @State private var configuring: String?
    @State private var inspecting: PluginManifest?
    @State private var dropTargeted = false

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
        ZStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    header(installedCount: host.entries.count)
                    if categories.count > 2 {
                        FlowLayout(spacing: 6, lineSpacing: 6) {
                            ForEach(categories, id: \.self) { c in
                                ArohaChip(c, selected: category == c) { category = c }
                            }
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

            if dropTargeted {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Theme.accentSoft)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                    )
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "plus.square.on.square")
                                .font(.system(size: 28, weight: .medium))
                                .foregroundStyle(Theme.accent)
                            Text("松开以安装 .arohaplugin 插件")
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(Theme.onBackground)
                        }
                        .padding(.horizontal, 20)
                        .padding(.vertical, 14)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline))
                    }
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .navigationTitle("模块")
        .onChange(of: tab) { category = "全部" }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted, perform: handleDrop)
        .sheet(item: Binding(get: { configuring.map(IdBox.init) }, set: { configuring = $0?.id })) { box in
            ModuleConfigSheet(pluginId: box.id) { configuring = nil }
        }
        .sheet(item: $inspecting) { m in
            PlannedDetailSheet(manifest: m) { inspecting = nil }
        }
    }

    private func header(installedCount: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text("模块")
                .font(.title.weight(.bold))
                .foregroundStyle(Theme.onBackground)
                .lineLimit(1)
                .fixedSize()
            ArohaSegments(items: ["已安装 · \(installedCount)", "发现"], selection: $tab)
                .fixedSize()
            Spacer(minLength: 8)
            ArohaSearchField("搜索模块…", text: $searchText, width: 184)
            Menu {
                Button {
                    installLocal()
                } label: {
                    Label("安装本地插件…", systemImage: "plus.square.on.square")
                }
                Button {
                    NSWorkspace.shared.open(ArohaPaths.plugins)
                } label: {
                    Label("打开插件文件夹", systemImage: "folder")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 30, height: 30)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
                    .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("更多操作")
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
        if Self.installBundle(url) { tab = 0 }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        let matching = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !matching.isEmpty else { return false }
        for provider in matching {
            let stream = AsyncStream<URL> { continuation in
                provider.loadDataRepresentation(forTypeIdentifier: UTType.fileURL.identifier) { data, _ in
                    if let data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                        continuation.yield(url)
                    }
                    continuation.finish()
                }
            }
            Task { @MainActor in
                for await url in stream {
                    if Self.installBundle(url) { tab = 0 }
                }
            }
        }
        return true
    }

    @MainActor
    private static func installBundle(_ url: URL) -> Bool {
        guard url.pathExtension == "arohaplugin" else {
            PluginHost.shared.toast = "请选择 .arohaplugin 插件文件夹"
            return false
        }
        do {
            let m = try ScriptPlugins.install(from: url)
            PluginHost.shared.toast = "已安装「\(m.name)」"
            return true
        } catch {
            PluginHost.shared.toast = "安装失败：\(error.localizedDescription)"
            return false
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
        let active = host.isActive(manifest.id)
        let homepage = moduleHomepageURL(manifest.homepageURL)
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(isOn ? Theme.onBackground : Theme.tertiaryText)
                    .frame(width: 36, height: 36)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(manifest.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if let homepage {
                    Button {
                        NSWorkspace.shared.open(homepage)
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 24, height: 24)
                            .background(Theme.surfaceHigh.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开项目主页")
                }
                Toggle("", isOn: Binding(get: { isOn }, set: { host.setEnabled(manifest.id, $0) }))
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .controlSize(.mini)
                    .labelsHidden()
            }
            Text(manifest.summary)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2, reservesSpace: true)
            HStack {
                Text(isOn ? (active ? "已启用" : "正在启用…") : "未启用")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isOn ? Theme.secondaryText : Theme.tertiaryText)
                Spacer()
                ArohaPill("配置", action: onConfigure)
            }
        }
        .padding(14)
        .background(hovering ? Theme.surfaceHover : Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(hovering ? Theme.onBackground.opacity(0.16) : Theme.outline, lineWidth: 1))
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
        let homepage = moduleHomepageURL(manifest.homepageURL)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: manifest.symbol)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 36, height: 36)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(manifest.name)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                    Text(manifest.category)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.tertiaryText)
                }
                Spacer(minLength: 6)
                if let homepage {
                    Button {
                        NSWorkspace.shared.open(homepage)
                    } label: {
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 24, height: 24)
                            .background(Theme.surfaceHigh.opacity(0.7), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("打开项目主页")
                }
            }
            Text(manifest.summary)
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(Theme.tertiaryText)
                .lineLimit(2, reservesSpace: true)
            HStack {
                Text("计划中")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                Spacer()
            }
        }
        .padding(14)
        .background(hovering ? Theme.surfaceHover : Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(hovering ? Theme.onBackground.opacity(0.16) : Theme.outline, lineWidth: 1))
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.14), value: hovering)
    }
}

struct PlannedDetailSheet: View {
    let manifest: PluginManifest
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            SheetHeader(
                symbol: manifest.symbol,
                title: manifest.name,
                subtitle: "\(manifest.category) · 计划中",
                homepageURL: manifest.homepageURL,
                close: close
            )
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
        .frame(width: 440, height: 260)
        .background(Theme.background)
    }
}

struct SheetHeader: View {
    let symbol: String
    let title: String
    let subtitle: String
    var homepageURL: String? = nil
    let close: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(Theme.onBackground)
                .frame(width: 36, height: 36)
                .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Theme.onBackground)
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Theme.tertiaryText)
            }
            Spacer()
            if let url = moduleHomepageURL(homepageURL) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(width: 28, height: 28)
                        .background(Theme.surfaceHigh, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开项目主页")
            }
            Button(action: close) {
                Image(systemName: "xmark.circle.fill").font(.title2).foregroundStyle(Theme.tertiaryText)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
        }
    }
}
