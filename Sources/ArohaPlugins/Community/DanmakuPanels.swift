import SwiftUI
import ArohaCore
import ArohaDanmaku
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// The control bar's danmaku button: uniform 28pt glass pill opening the obsidian frosted panel.
struct DanmakuButton: View {
    @State private var dm = DanmakuStore.shared
    @State private var hovering = false

    var body: some View {
        let highlighted = dm.panelOpen || dm.enabled
        Button {
            dm.panelOpen.toggle()
        } label: {
            PlayerGlyph(.danmaku)
                .foregroundStyle(highlighted ? Theme.accent : Theme.Panel.ink.opacity(hovering ? 0.9 : 0.6))
                .frame(width: 28, height: 28)
                .background(
                    dm.panelOpen ? Theme.accentSoft : (hovering ? Theme.Panel.ink.opacity(0.10) : .clear),
                    in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.button, style: .continuous)
                        .strokeBorder(dm.panelOpen ? Theme.accentBorder : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("弹幕：\(dm.statusLine)")
        .accessibilityLabel("弹幕")
        .accessibilityIdentifier("aroha.danmaku")
        .popover(isPresented: $dm.panelOpen, arrowEdge: .top) {
            DanmakuPanel()
                .frostedPanel(cornerRadius: Radius.panel)
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.player.dismissIdlePopovers"))) { _ in
            dm.panelOpen = false
        }
        .onChange(of: dm.panelOpen) { _, open in PlayerModel.shared.holdControls("aroha.danmaku.panel", open) }
        .onDisappear { PlayerModel.shared.holdControls("aroha.danmaku.panel", false) }
    }
}

/// Settings, manual search, and comment list in unified obsidian frosted glass.
struct DanmakuPanel: View {
    @State private var dm = DanmakuStore.shared
    @State private var tab = 0
    @Namespace private var tabNS

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Toggle("弹幕", isOn: $dm.enabled)
                    .toggleStyle(.switch)
                    .tint(Theme.accent)
                    .controlSize(.small)
                    .font(.system(size: FontSize.row, weight: .semibold))
                    .foregroundStyle(Theme.Panel.ink)
                    .fixedSize()
                Spacer(minLength: 8)
                HStack(spacing: 2) {
                    tabPill("设置", index: 0)
                    tabPill("匹配", index: 1)
                    tabPill("列表", index: 2)
                }
                .padding(2)
                .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                .animation(Motion.selection, value: tab)
            }
            Text(dm.statusLine)
                .font(.system(size: FontSize.footnote))
                .foregroundStyle(Theme.Panel.ink.opacity(0.62))
                .lineLimit(1)
                .truncationMode(.tail)
            Rectangle().fill(Theme.Panel.divider).frame(height: 1)
            switch tab {
            case 0: settings
            case 1: search.frame(height: 296)
            default: list.frame(height: 296)
            }
        }
        .padding(16)
        .frame(width: 388, alignment: .topLeading)
        .foregroundStyle(Theme.Panel.ink)
        .tint(Theme.accent)
        .onAppear { if dm.hasProblem { tab = 1 } }
    }

    private func tabPill(_ title: String, index: Int) -> some View {
        let active = tab == index
        return Button {
            withAnimation(Motion.selection) { tab = index }
        } label: {
            Text(title)
                .font(.system(size: FontSize.footnote, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Theme.Panel.ink : Theme.Panel.ink.opacity(0.6))
                .padding(.horizontal, 11)
                .frame(height: 23)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: Radius.extraSmall, style: .continuous)
                            .fill(Theme.Panel.ink.opacity(0.16))
                            .matchedGeometryEffect(id: "dmTab", in: tabNS)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 11) {
            slider("透明度", value: $dm.opacity, in: 0.2...1, format: { "\(Int(($0 * 100).rounded()))%" })
            slider("字号", value: $dm.scale, in: 0.6...1.8, format: { String(format: "%.1f×", $0) })
            slider("显示区域", value: $dm.area, in: 0.25...1, step: 0.25, format: { $0 >= 0.99 ? "全屏" : "上方 \(Int(($0 * 100).rounded()))%" })
            slider("速度", value: Binding(get: { 16 - dm.duration }, set: { dm.duration = 16 - $0 }), in: 2...12,
                   format: { String(format: "%.0f 秒", 16 - $0) })
            slider("密度", value: $dm.density, in: 0.1...1, format: { "\(Int(($0 * 100).rounded()))%" })

            HStack(spacing: 8) {
                Text("时间偏移")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.Panel.label)
                    .frame(width: 58, alignment: .leading)
                Stepper(value: $dm.offset, in: -60...60, step: 0.5) {
                    Text(String(format: "%+.1f 秒", dm.offset))
                        .font(.system(size: FontSize.body).monospacedDigit())
                        .fixedSize()
                }
                Spacer()
                Button("重置") { dm.offset = 0 }
                    .font(.system(size: FontSize.footnote, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(dm.offset == 0 ? Theme.Panel.ink.opacity(0.32) : Theme.accent)
                    .disabled(dm.offset == 0)
            }

            Rectangle().fill(Theme.Panel.divider).frame(height: 1)

            HStack(alignment: .center, spacing: 8) {
                Text("过滤")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.Panel.label)
                    .frame(width: 58, alignment: .leading)
                HStack(spacing: 12) {
                    Toggle("顶部", isOn: $dm.hideTop)
                    Toggle("底部", isOn: $dm.hideBottom)
                    Toggle("彩色", isOn: $dm.hideColored)
                }
                .toggleStyle(.checkbox)
                .tint(Theme.accent)
                .font(.system(size: FontSize.body))
                .fixedSize()
                Spacer(minLength: 0)
            }
            HStack(alignment: .center, spacing: 8) {
                Text("选项")
                    .font(.system(size: FontSize.body))
                    .foregroundStyle(Theme.Panel.label)
                    .frame(width: 58, alignment: .leading)
                HStack(spacing: 12) {
                    Toggle("避让字幕", isOn: $dm.avoidSubtitles)
                    Toggle("繁转简", isOn: $dm.simplifiedChinese)
                }
                .toggleStyle(.checkbox)
                .tint(Theme.accent)
                .font(.system(size: FontSize.body))
                .fixedSize()
                Spacer(minLength: 0)
            }
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                        format: @escaping (Double) -> String) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: FontSize.body))
                .foregroundStyle(Theme.Panel.label)
                .frame(width: 58, alignment: .leading)
            ArohaSlider(value: value, in: range, step: step)
            Text(format(value.wrappedValue))
                .font(.system(size: FontSize.footnote).monospacedDigit())
                .frame(width: 56, alignment: .trailing)
                .foregroundStyle(Theme.Panel.ink.opacity(0.68))
        }
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("输入番名搜索…", text: $dm.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: FontSize.control))
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Theme.Panel.fill, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.button, style: .continuous).strokeBorder(Theme.Panel.ink.opacity(0.12)))
                    .onSubmit { dm.runSearch() }
                    .accessibilityIdentifier("aroha.danmaku.search")
                Button {
                    dm.runSearch()
                } label: {
                    Text("搜索")
                        .font(.system(size: FontSize.body, weight: .semibold))
                        .foregroundStyle(Theme.onAccent)
                        .padding(.horizontal, 12)
                        .frame(height: 28)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
                .opacity(dm.searching ? 0.5 : 1)
                .disabled(dm.searching)
            }
            if dm.searching { ProgressView().controlSize(.small) }
            if let e = dm.searchError { Text(e).font(.system(size: FontSize.body)).foregroundStyle(Theme.warning) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(dm.results) { anime in
                        DisclosureGroup {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(anime.episodes) { ep in
                                    Button {
                                        dm.choose(anime: anime, episode: ep)
                                    } label: {
                                        Text(ep.title)
                                            .font(.system(size: FontSize.body))
                                            .foregroundStyle(Theme.Panel.ink.opacity(0.85))
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 5)
                                            .background(Theme.Panel.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: Radius.extraSmall))
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(.top, 4)
                        } label: {
                            Text(anime.title.replacingOccurrences(of: "from dandan", with: "").trimmingCharacters(in: .whitespaces))
                                .font(.system(size: FontSize.control, weight: .medium))
                                .foregroundStyle(Theme.Panel.ink)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Theme.Panel.ink.opacity(0.05), in: RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
                    }
                }
            }
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(dm.comments) { c in
                        Button {
                            PlayerModel.shared.seek(to: max(0, c.time + dm.offset - 1))
                        } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(String(format: "%02d:%02d", Int(c.time) / 60, Int(c.time) % 60))
                                    .font(.system(size: FontSize.footnote).monospacedDigit())
                                    .foregroundStyle(Theme.Panel.ink.opacity(0.5))
                                    .frame(width: 42, alignment: .leading)
                                Text(c.text)
                                    .font(.system(size: FontSize.body))
                                    .foregroundStyle(Theme.Panel.ink.opacity(0.9))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(c.id)
                    }
                }
            }
            .onAppear {
                let now = PlayerModel.shared.position - dm.offset
                if let c = dm.comments.first(where: { $0.time >= now - 2 }) { proxy.scrollTo(c.id, anchor: .top) }
            }
        }
    }
}

/// Over the video when no danmaku matched, and the inline panel opened from it or the menu.
struct DanmakuHUD: View {
    @State private var dm = DanmakuStore.shared

    var body: some View {
        ZStack {
            VStack {
                Spacer()
                if dm.bannerShown { banner.padding(.bottom, 150) }
            }
            if dm.inlinePanel {
                DanmakuPanel()
                    .frostedPanel(cornerRadius: Radius.panel)
                    .overlay(alignment: .topTrailing) {
                        Button { dm.inlinePanel = false } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: FontSize.largeTitle))
                                .foregroundStyle(Theme.Panel.ink.opacity(0.6))
                        }
                        .buttonStyle(.plain)
                        .padding(10)
                    }
                    .shadow(color: Theme.Panel.shade.opacity(0.45), radius: 24, y: 10)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.player.dismissIdlePopovers"))) { _ in
            dm.inlinePanel = false
        }
        .onChange(of: dm.inlinePanel) { _, open in PlayerModel.shared.holdControls("aroha.danmaku.inline", open) }
        .onDisappear { PlayerModel.shared.holdControls("aroha.danmaku.inline", false) }
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.bubble").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text({ if case .failed = dm.status { return "弹幕加载失败" }; return "未自动匹配到弹幕" }())
                    .font(.system(size: FontSize.text, weight: .semibold))
                Text({ if case .notMatched(let q) = dm.status { return "「\(q)」" }; return dm.statusLine }())
                    .font(.system(size: FontSize.body)).foregroundStyle(Theme.Panel.ink.opacity(0.72)).lineLimit(1)
            }
            Button {
                dm.bannerShown = false
                dm.inlinePanel = true
            } label: {
                Text("手动搜索")
                    .font(.system(size: FontSize.body, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(Theme.accent, in: RoundedRectangle(cornerRadius: Radius.button, style: .continuous))
            }
            .buttonStyle(.plain)
            Button {
                dm.bannerShown = false
            } label: {
                Image(systemName: "xmark").font(.system(size: FontSize.body, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.Panel.ink.opacity(0.7))
            .help("关闭")
        }
        .foregroundStyle(Theme.Panel.ink)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frostedPanel(cornerRadius: Radius.medium)
        .accessibilityIdentifier("aroha.danmaku.banner")
        .task {
            try? await Task.sleep(for: .seconds(12))
            dm.bannerShown = false
        }
    }
}

/// Module config view: clean grouped cards (no nested Form(.grouped)).
struct DanmakuConfigView: View {
    @State private var dm = DanmakuStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ArohaListBox {
                toggleRow("打开视频时默认显示弹幕", isOn: $dm.enabled)
                ArohaHairline()
                toggleRow("避让字幕", isOn: $dm.avoidSubtitles)
                ArohaHairline()
                toggleRow("繁体弹幕转简体", isOn: $dm.simplifiedChinese)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("默认过滤")
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
                ArohaListBox {
                    toggleRow("隐藏顶部弹幕", isOn: $dm.hideTop)
                    ArohaHairline()
                    toggleRow("隐藏底部弹幕", isOn: $dm.hideBottom)
                    ArohaHairline()
                    toggleRow("隐藏彩色弹幕", isOn: $dm.hideColored)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("外观")
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
                ArohaListBox {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("弹幕不透明度").font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
                            Spacer()
                            Text("\(Int((dm.opacity * 100).rounded()))%")
                                .font(.system(size: FontSize.control).monospacedDigit())
                                .foregroundStyle(Theme.secondaryText)
                        }
                        ArohaSlider(value: $dm.opacity, in: 0.2...1.0, step: 0.05)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    ArohaHairline()
                    HStack {
                        Text("显示区域").font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
                        Spacer()
                        Picker("", selection: $dm.area) {
                            Text("顶部 1/4").tag(0.25)
                            Text("半屏 1/2").tag(0.5)
                            Text("3/4 屏").tag(0.75)
                            Text("全屏").tag(1.0)
                        }
                        .labelsHidden()
                        .fixedSize()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("弹幕来源")
                    .font(.system(size: FontSize.body, weight: .medium))
                    .foregroundStyle(Theme.tertiaryText)
                    .padding(.leading, 4)
                ArohaListBox {
                    Text(sourceLine)
                        .font(.system(size: FontSize.body))
                        .foregroundStyle(Theme.secondaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                }
            }
        }
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
            Spacer()
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .tint(Theme.accent)
                .controlSize(.small)
                .labelsHidden()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var sourceLine: String {
        switch DanmakuSource.preferred() {
        case .dandanMirror:
            "弹弹play 镜像（api.danmaku.weeblify.app）；写入 ~/Library/Application Support/Aroha/danmu_relay.json 可切至自建中继"
        case .relay(let url, _):
            "自建中继：\(url)（不可用时自动回退至弹弹play 镜像）"
        }
    }
}
