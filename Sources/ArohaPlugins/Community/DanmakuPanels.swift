import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// The control bar's danmaku button (v1 `ArohaDanmakuButton`): opens the panel; badged when nothing matched.
struct DanmakuButton: View {
    @State private var dm = DanmakuStore.shared

    var body: some View {
        Button {
            dm.panelOpen.toggle()
        } label: {
            Image(systemName: dm.enabled ? "text.bubble.fill" : "text.bubble")
                .font(.system(size: 17, weight: .medium))
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .overlay(alignment: .topTrailing) {
                    if dm.hasProblem { Circle().fill(Theme.accent).frame(width: 7, height: 7).offset(x: -3, y: 4) }
                }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(dm.panelOpen ? 1 : 0.9))
        .help("弹幕：\(dm.statusLine)")
        .accessibilityLabel("弹幕")
        .accessibilityIdentifier("aroha.danmaku")
        .popover(isPresented: $dm.panelOpen, arrowEdge: .top) {
            DanmakuPanel()
                .environment(\.colorScheme, .dark)
        }
        // The popover hangs from the control bar: keep the bar while it is open.
        .onChange(of: dm.panelOpen) { _, open in PlayerModel.shared.holdControls("aroha.danmaku.panel", open) }
        .onDisappear { PlayerModel.shared.holdControls("aroha.danmaku.panel", false) }
    }
}

/// Settings and the list (v1 `ArohaDanmakuPanel`): opacity, size, area, speed, density, offset, filters; manual search.
struct DanmakuPanel: View {
    @State private var dm = DanmakuStore.shared
    @State private var tab = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Toggle("显示弹幕", isOn: $dm.enabled)
                    .toggleStyle(.switch)
                    .font(.system(size: 13.5, weight: .semibold))
                    .fixedSize()
                Spacer(minLength: 8)
                Picker("", selection: $tab) {
                    Text("设置").tag(0)
                    Text("匹配").tag(1)
                    Text("列表").tag(2)
                }
                .pickerStyle(.segmented)
                .frame(width: 174)
                .labelsHidden()
            }
            Text(dm.statusLine)
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.66))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Divider().overlay(Color.white.opacity(0.10))
            switch tab {
            case 0: settings
            case 1: search.frame(height: 300)
            default: list.frame(height: 300)
            }
        }
        .padding(16)
        .frame(width: 392, alignment: .topLeading)
        .onAppear { if dm.hasProblem { tab = 1 } }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 10) {
            slider("透明度", value: $dm.opacity, in: 0.2...1, format: { "\(Int($0 * 100))%" })
            slider("字号", value: $dm.scale, in: 0.6...1.8, format: { String(format: "%.1f×", $0) })
            slider("显示区域", value: $dm.area, in: 0.25...1, step: 0.25, format: { $0 >= 1 ? "全屏" : "上方 \(Int($0 * 100))%" })
            slider("速度", value: Binding(get: { 16 - dm.duration }, set: { dm.duration = 16 - $0 }), in: 2...12,
                   format: { String(format: "%.0f 秒", 16 - $0) })
            slider("密度", value: $dm.density, in: 0.1...1, format: { "\(Int($0 * 100))%" })

            HStack(spacing: 8) {
                Text("时间偏移")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 60, alignment: .leading)
                Stepper(value: $dm.offset, in: -60...60, step: 0.5) {
                    Text(String(format: "%+.1f 秒", dm.offset))
                        .font(.system(size: 12).monospacedDigit())
                        .fixedSize()
                }
                Spacer()
                Button("归零") { dm.offset = 0 }
                    .font(.system(size: 11.5))
                    .disabled(dm.offset == 0)
            }

            Divider().overlay(Color.white.opacity(0.10))

            HStack(alignment: .center, spacing: 8) {
                Text("屏蔽过滤")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 60, alignment: .leading)
                HStack(spacing: 12) {
                    Toggle("隐藏顶部", isOn: $dm.hideTop)
                    Toggle("隐藏底部", isOn: $dm.hideBottom)
                    Toggle("隐藏彩色", isOn: $dm.hideColored)
                }
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
                .fixedSize()
                Spacer(minLength: 0)
            }
            Toggle("避让字幕（底部留出字幕空间）", isOn: $dm.avoidSubtitles)
                .toggleStyle(.checkbox)
                .font(.system(size: 12))
        }
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double? = nil,
                        format: @escaping (Double) -> String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.84))
                .frame(width: 60, alignment: .leading)
            if let step { Slider(value: value, in: range, step: step) } else { Slider(value: value, in: range) }
            Text(format(value.wrappedValue))
                .font(.system(size: 12).monospacedDigit())
                .frame(width: 64, alignment: .trailing)
                .foregroundStyle(.white.opacity(0.68))
        }
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .notMatched = dm.status {
                Text("自动匹配没找到这部番。在下面搜索番名，选中对应的集即可；这部剧之后的集会自动沿用。")
                    .font(.callout)
            }
            HStack {
                TextField("番名（中文、日文或罗马音）", text: $dm.searchText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { dm.runSearch() }
                    .accessibilityIdentifier("aroha.danmaku.search")
                Button("搜索") { dm.runSearch() }.keyboardShortcut(.defaultAction).disabled(dm.searching)
            }
            if dm.searching { ProgressView().controlSize(.small) }
            if let e = dm.searchError { Text(e).font(.callout).foregroundStyle(.orange) }
            List {
                ForEach(dm.results) { anime in
                    DisclosureGroup(anime.title.replacingOccurrences(of: "from dandan", with: "")) {
                        ForEach(anime.episodes) { ep in
                            Button(ep.title) { dm.choose(anime: anime, episode: ep) }
                                .buttonStyle(.link)
                        }
                    }
                }
            }
            .listStyle(.inset)
        }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            List(dm.comments) { c in
                Button {
                    PlayerModel.shared.seek(to: max(0, c.time + dm.offset - 1))
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(String(format: "%02d:%02d", Int(c.time) / 60, Int(c.time) % 60))
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .leading)
                        Text(c.text).lineLimit(1)
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            // Opens at what is playing now, not at the episode's first comment.
            .onAppear {
                let now = PlayerModel.shared.position - dm.offset
                if let c = dm.comments.first(where: { $0.time >= now - 2 }) { proxy.scrollTo(c.id, anchor: .top) }
            }
        }
    }
}

/// Over the video when no danmaku matched (v1 `ArohaDanmakuBanner`), and the panel opened from it or the menu.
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
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        Button { dm.inlinePanel = false } label: { Image(systemName: "xmark.circle.fill").font(.title2) }
                            .buttonStyle(.plain)
                            .padding(8)
                    }
                    .environment(\.colorScheme, .dark)
                    .shadow(radius: 20)
            }
        }
        .onChange(of: dm.inlinePanel) { _, open in PlayerModel.shared.holdControls("aroha.danmaku.inline", open) }
        .onDisappear { PlayerModel.shared.holdControls("aroha.danmaku.inline", false) }
    }

    private var banner: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.bubble").font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text({ if case .failed = dm.status { return "弹幕加载失败" }; return "没有自动匹配到弹幕" }()).font(.headline)
                Text({ if case .notMatched(let q) = dm.status { return "「\(q)」· 搜索番名后选中对应的集" }; return dm.statusLine }())
                    .font(.callout).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            Button("手动搜索") {
                dm.bannerShown = false
                dm.inlinePanel = true
            }
            .buttonStyle(.borderedProminent)
            Button {
                dm.bannerShown = false
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.plain)
            .help("关闭")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityIdentifier("aroha.danmaku.banner")
        .task {
            try? await Task.sleep(for: .seconds(12))
            dm.bannerShown = false
        }
    }
}

/// The module's config (v1 Modules page card): default visibility, filters, opacity, area, source.
struct DanmakuConfigView: View {
    @State private var dm = DanmakuStore.shared

    var body: some View {
        Form {
            Section {
                Toggle("打开视频时默认显示弹幕", isOn: $dm.enabled)
                Toggle("避让字幕（底部留出字幕空间）", isOn: $dm.avoidSubtitles)
            } footer: {
                Text("自动匹配当前剧集并加载弹幕，底部自动留出字幕空间。").foregroundStyle(.secondary)
            }
            Section("默认过滤") {
                Toggle("隐藏顶部弹幕", isOn: $dm.hideTop)
                Toggle("隐藏底部弹幕", isOn: $dm.hideBottom)
                Toggle("隐藏彩色弹幕", isOn: $dm.hideColored)
            }
            Section {
                LabeledContent("弹幕不透明度") {
                    HStack {
                        Slider(value: $dm.opacity, in: 0.2...1.0, step: 0.05).frame(width: 180)
                        Text("\(Int((dm.opacity * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
                Picker("显示区域", selection: $dm.area) {
                    Text("顶部 1/4").tag(0.25)
                    Text("半屏 1/2").tag(0.5)
                    Text("3/4 屏").tag(0.75)
                    Text("全屏").tag(1.0)
                }
            }
            Section("弹幕来源") {
                Text(sourceLine).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
        }
        .formStyle(.grouped)
    }

    private var sourceLine: String {
        switch DanmakuSource.preferred() {
        case .dandanMirror:
            "弹弹play 镜像（api.danmaku.weeblify.app）。在 ~/Library/Application Support/Aroha/danmu_relay.json 写入 {\"url\": …, \"token\": …} 可改用自建 danmu_api 中继，连不上时自动回退到镜像。"
        case .relay(let url, _):
            "自建中继：\(url)（连不上时自动回退到弹弹play 镜像）"
        }
    }
}
