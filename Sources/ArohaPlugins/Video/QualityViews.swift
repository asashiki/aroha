import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

// MARK: - Control bar button + popover

/// The control bar's quality & VideoToolbox interpolation button, opening the dark frosted popover.
struct QualityButton: View {
    let state: QualityState
    let player: PlayerModel
    @State private var open = false
    @State private var hovering = false

    var body: some View {
        let highlighted = open || state.compare
        Button { open.toggle() } label: {
            Text(state.compare ? "原画" : "画面")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(highlighted ? Theme.accent : .white.opacity(hovering ? 1 : 0.88))
                .padding(.horizontal, 9)
                .frame(height: 28)
                .background(
                    highlighted ? Theme.accentSoft : (hovering ? Color.white.opacity(0.10) : .clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(highlighted ? Theme.accentBorder : .clear, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("画面：\(state.qualityPillLabel)")
        .accessibilityIdentifier("aroha.quality")
        .popover(isPresented: $open, arrowEdge: .top) {
            QualityPopover(state: state)
                .frostedPanel(cornerRadius: 16)
                .onChange(of: state.debugHud) { open = false }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("aroha.player.dismissIdlePopovers"))) { _ in
            open = false
        }
        .onChange(of: open) { _, isOpen in player.holdControls("aroha.quality.panel", isOpen) }
        .onDisappear { player.holdControls("aroha.quality.panel", false) }
    }
}

private struct QualityCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct QualityPopover: View {
    @Bindable var state: QualityState
    @State private var filterPage = 0
    @Namespace private var filterNS
    @Namespace private var clarityNS
    @Namespace private var interpNS

    private static let glide = Animation.spring(response: 0.24, dampingFraction: 0.85)

    private var isAbove1080pOrHDR: Bool { state.source.map { $0.isAbove1080p || $0.hdr } ?? false }
    private var interpDisabled: Bool { isAbove1080pOrHDR || state.isPreInterpolated }
    private var moreFilters: Bool { QualityState.moreFiltersOn }
    private var visibleFilters: [QualityFilter] { QualityFilters.visible(styleOn: moreFilters) }
    private var filterPageCount: Int { max(1, (visibleFilters.count + 5) / 6) }
    private var currentFilters: [QualityFilter] {
        let clamped = min(max(filterPage, 0), filterPageCount - 1)
        let start = clamped * 6
        let end = min(start + 6, visibleFilters.count)
        return Array(visibleFilters[start..<end])
    }

    private var statusTag: String {
        if state.compare { return "原画对比" }
        if state.isPreInterpolated { return "离线预补帧" }
        if state.tier == "auto", let s = state.source, s.isAbove1080p || s.hdr { return "原画直通" }
        return state.recipe?.label ?? "自动"
    }

    private var interpStatusText: String {
        if state.interpUnavailable { return "补帧不可用 · 原帧" }
        return (state.protecting ? "同步保护 · " : state.speedBypassNote.isEmpty ? "" : "自适应 · ") + state.interpFpsReadout
    }

    private func shortFilterName(_ f: QualityFilter) -> String {
        switch f.id {
        case "warm": "暖调"
        case "cool": "冷调"
        default: f.label
        }
    }

    var body: some View {
        let _ = ThemeState.shared.accent
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 6) {
                Text("画面")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer(minLength: 6)
                if state.hasShowOverride {
                    Button("恢复全局") { state.resetShowOverride() }
                        .buttonStyle(.plain)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.58))
                }
                Text(statusTag)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
                    .help(state.liveExplanation)
                Button {
                    if let url = URL(string: "https://github.com/asashiki/aroha-anime-engine") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Image(systemName: "questionmark.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("了解画质与补帧引擎说明")
            }

            // Section 1: Filters (strictly at most 2 rows of 3, 1-line pills, optional pager when > 6).
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    sectionTitle("滤镜")
                    Spacer()
                    if filterPageCount > 1 {
                        HStack(spacing: 4) {
                            pagerButton("chevron.left", disabled: filterPage <= 0) {
                                filterPage = max(0, filterPage - 1)
                            }
                            Text("\(min(filterPage, filterPageCount - 1) + 1)/\(filterPageCount)")
                                .font(.system(size: 10.5).monospacedDigit())
                                .foregroundStyle(.white.opacity(0.5))
                            pagerButton("chevron.right", disabled: filterPage >= filterPageCount - 1) {
                                filterPage = min(filterPageCount - 1, filterPage + 1)
                            }
                        }
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(currentFilters, id: \.id) { f in
                        let selected = (state.activeFilter?.id ?? "none") == f.id && !state.compare
                        compactPill(title: shortFilterName(f), selected: selected, matchId: "filterActive", namespace: filterNS) {
                            withAnimation(Self.glide) {
                                state.compare = false
                                state.filter = f.id
                            }
                        }
                        .help(f.note)
                    }
                }
                .animation(Self.glide, value: state.filter)
                .animation(Self.glide, value: state.compare)
            }

            // Section 2: Clarity (compact 1-line pills with smooth gliding active highlight).
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    sectionTitle("清晰度")
                    Spacer()
                    Text(state.tierLabel)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.56))
                        .lineLimit(1)
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    compactPill(title: "自动", selected: state.tier == "auto" && !state.compare, matchId: "clarityActive", namespace: clarityNS) {
                        withAnimation(Self.glide) {
                            state.compare = false
                            state.tier = "auto"
                        }
                    }
                    .help("按片源分辨率与码率自动匹配配方")

                    ForEach(QualityRecipes.all, id: \.id) { r in
                        compactPill(title: r.label, selected: state.tier == r.id && !state.compare, matchId: "clarityActive", namespace: clarityNS) {
                            withAnimation(Self.glide) {
                                state.compare = false
                                state.tier = r.id
                            }
                        }
                        .help(r.note)
                    }
                }
                .animation(Self.glide, value: state.tier)
                .animation(Self.glide, value: state.compare)
            }

            // Section 3: Interpolation (single clean 3-segment gliding pill bar).
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    sectionTitle("流畅度")
                    Spacer()
                    Text(interpStatusText)
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.56))
                }
                HStack(spacing: 3) {
                    interpSegment(0, title: "关闭", help: "原生帧率直通", disabled: state.isPreInterpolated)
                    interpSegment(1, title: "2× 流畅", help: "VTLowLatency 2× 补帧（24→48fps · 低功耗）", disabled: interpDisabled)
                    interpSegment(2, title: "跟随屏幕", help: "依当前倍速、刷新率与播放负载调整补帧", disabled: interpDisabled)
                }
                .padding(3)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 0.75))
                .animation(Self.glide, value: state.interpMode)
                .animation(Self.glide, value: state.interpolation)
                .animation(Self.glide, value: state.compare)
            }

            Rectangle().fill(Color.white.opacity(0.09)).frame(height: 1)

            HStack {
                Toggle("原画对比 (C)", isOn: $state.compare)
                    .toggleStyle(.checkbox)
                    .tint(Theme.accent)
                    .font(.system(size: 12))
                Spacer()
                Toggle("调试 HUD", isOn: $state.debugHud)
                    .toggleStyle(.checkbox)
                    .tint(Theme.accent)
                    .font(.system(size: 12))
            }
        }
        .foregroundStyle(.white)
        .tint(Theme.accent)
        .padding(14)
        .frame(width: 340)
        .onChange(of: filterPageCount) { _, count in
            if filterPage >= count { filterPage = max(0, count - 1) }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 11.5, weight: .medium)).foregroundStyle(.white.opacity(0.62))
    }

    private func pagerButton(_ symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(disabled ? 0.25 : 0.78))
                .frame(width: 20, height: 20)
                .background(Color.white.opacity(disabled ? 0.03 : 0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    private func compactPill(title: String, selected: Bool, matchId: String, namespace: Namespace.ID, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected ? Theme.accent : .white.opacity(0.84))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white.opacity(0.05))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.09), lineWidth: 0.75))
                    if selected {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Theme.accentSoft)
                            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Theme.accentBorder, lineWidth: 1))
                            .matchedGeometryEffect(id: matchId, in: namespace)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(QualityCardButtonStyle())
    }

    private func interpSegment(_ mode: Int, title: String, help: String, disabled: Bool) -> some View {
        let active = !disabled && state.interpMode == mode && !state.compare
        return Button {
            guard !disabled else { return }
            withAnimation(Self.glide) {
                state.compare = false
                state.setInterpMode(mode)
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? Theme.accent : .white.opacity(disabled ? 0.32 : 0.78))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background {
                    if active {
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(Theme.accentSoft)
                            .overlay(RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .strokeBorder(Theme.accentBorder, lineWidth: 1))
                            .matchedGeometryEffect(id: "interpActive", in: interpNS)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(QualityCardButtonStyle())
        .disabled(disabled)
        .help(help)
    }
}

// MARK: - A/B Compare Overlay

/// Persistent sleek top-center capsule while A/B original-picture compare (`C`) is active.
struct QualityCompareOverlay: View {
    let state: QualityState
    let player: PlayerModel

    var body: some View {
        if state.compare && player.isActive {
            VStack {
                HStack(spacing: 7) {
                    Image(systemName: "rectangle.split.2x1")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(Theme.accent)
                    Text("原画对比中 · 按 C 恢复")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .frostedPanel(cornerRadius: 999)
                .padding(.top, 60)
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .accessibilityIdentifier("aroha.quality.compareBanner")
        }
    }
}

// MARK: - Debug HUD

/// Render-chain telemetry read from mpv once a second, only while the HUD is shown.
struct QualityStats: Equatable, Sendable {
    var delayed10s = 0
    var dropped10s = 0
    var totalDropped = 0
    var actualFps: Double = 0
    var interpMs: Double = 0
    var interpMode = ""
    var synthesized = 0
    var vo = ""
    var hwdec = ""
    var thermal: ProcessInfo.ThermalState = .nominal

    var thermalLabel: String {
        switch thermal {
        case .nominal: "正常"
        case .fair: "温热"
        case .serious: "降频"
        case .critical: "过热"
        @unknown default: "未知"
        }
    }
}

/// Apple-Pro telemetry HUD for the quality & interpolation engine, mirrored with `PlayerStatsHUD` at topTrailing.
struct QualityHud: View {
    let state: QualityState
    let player: PlayerModel
    @State private var stats = QualityStats()
    @State private var history: [(t: Double, delayed: Int, dropped: Int)] = []

    private var statusBadge: String {
        if state.compare { return "原画对比" }
        if state.isPreInterpolated { return "离线预补帧" }
        if state.tier == "auto", let s = state.source, s.isAbove1080p || s.hdr { return "原画直通" }
        return state.recipe?.label ?? (state.tier == "auto" ? "自动" : QualityRecipes.named(state.tier)?.label ?? "自动")
    }

    private var claritySummary: String {
        if state.compare { return "原画对比 · 直通" }
        if state.shaderPasses > 0 { return "\(state.tierLabel) · \(state.shaderPasses) Pass" }
        return state.tierLabel
    }

    private var interpSummary: String {
        let srcInt = Int(state.resolvedSourceFps.rounded())
        if state.compare { return "原画对比 · \(srcInt)fps" }
        if state.isPreInterpolated { return state.interpFpsReadout }
        if let s = state.source, s.isAbove1080p || s.hdr { return "4K / HDR 不支持" }
        if state.interpMode == 0 { return "关闭 · \(srcInt)fps" }
        if let out = state.resolvedInterpOutputFps {
            let outInt = Int(out.rounded())
            let prefix = state.protecting ? "同步保护" : state.interpMode == 1 ? "2×" : "跟随"
            if outInt > srcInt { return "\(prefix) · \(srcInt) → \(outInt)fps" }
        }
        return state.protecting ? "同步保护 · 原帧 \(srcInt)fps" : "原帧 \(srcInt)fps"
    }

    private var sourceSummary: String {
        if let s = state.source {
            var parts = ["\(s.width)×\(s.height)", "\(Int(s.fps.rounded()))fps"]
            let codec = s.codec.components(separatedBy: " / ").first ?? s.codec
            if !codec.isEmpty { parts.append(codec.uppercased()) }
            if s.hdr { parts.append("HDR") }
            return parts.joined(separator: " · ")
        }
        let v = player.video
        if v.width > 0 && v.height > 0 {
            let fpsVal = v.fps > 0 ? v.fps : 23.976
            return "\(v.width)×\(v.height) · \(Int(fpsVal.rounded()))fps"
        }
        return "-"
    }

    private var outputFpsSummary: String {
        let disp = Int(state.resolvedDisplayFps.rounded())
        if stats.actualFps > 1 {
            return String(format: "%.1f fps / %d Hz", stats.actualFps, disp)
        }
        return "— / \(disp) Hz"
    }

    private var droppedSummary: String {
        if stats.delayed10s > 0 {
            return "迟到 \(stats.delayed10s) · 丢帧 \(stats.dropped10s) / \(stats.totalDropped)"
        }
        return "10s \(stats.dropped10s) · 累计 \(stats.totalDropped)"
    }

    private var thermalSummary: String {
        if stats.interpMs > 0.01 {
            return "\(stats.thermalLabel) · \(String(format: "%.1f ms", stats.interpMs))"
        }
        return stats.thermalLabel
    }

    private var loadPercent: Int {
        Int((max(0, state.predictedLoad) * 100).rounded())
    }

    var body: some View {
        let _ = ThemeState.shared.accent
        if state.debugHud && player.isActive {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text("画面引擎")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(rgb: 0xF5F5F7))
                    Spacer(minLength: 4)
                    Text(statusBadge)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.88))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.10), in: Capsule())
                }

                hudDivider

                // Group 1: Clarity recipe, filter, and interpolation
                VStack(spacing: 5) {
                    metric("清晰度", claritySummary)
                    if let f = state.activeFilter, state.shaderPasses > 0 {
                        metric("滤镜", f.label)
                    }
                    metric("流畅度", interpSummary)
                }

                hudDivider

                // Group 2: GPU estimated load bar
                VStack(alignment: .leading, spacing: 6) {
                    metric("预估负载", "\(loadPercent)%")
                    GeometryReader { geo in
                        let fraction = min(max(state.predictedLoad, 0), 1)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(.white.opacity(0.12))
                            if fraction > 0.001 {
                                Capsule()
                                    .fill(Theme.accent)
                                    .frame(width: max(3, geo.size.width * fraction))
                            }
                        }
                    }
                    .frame(height: 3)
                }

                hudDivider

                // Group 3: Source, live output FPS, dropped frames, thermal
                VStack(spacing: 5) {
                    metric("片源", sourceSummary)
                    metric("滤镜估算", outputFpsSummary)
                    metric("音画偏差", String(format: "%+.0f ms", player.stats.avsync * 1000))
                    metric("丢帧", droppedSummary)
                    metric("热状态", thermalSummary)
                }
            }
            .padding(14)
            .frame(width: 276, alignment: .leading)
            .frostedPanel(cornerRadius: 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            .padding(.top, 56)
            .padding(.trailing, 16)
            .allowsHitTesting(false)
            .accessibilityIdentifier("aroha.hud")
            .task { await poll() }
        }
    }

    private var hudDivider: some View {
        Rectangle()
            .fill(.white.opacity(0.08))
            .frame(height: 1)
    }

    private func metric(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.52))
                .frame(width: 56, alignment: .leading)
            Spacer(minLength: 4)
            Text(value)
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(Color(rgb: 0xF5F5F7, opacity: 0.92))
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    /// Runs only while the HUD is on screen (the view's task is cancelled when it goes away).
    private func poll() async {
        while !Task.isCancelled {
            func int(_ name: String) async -> Int? { Int(await player.property(name) ?? "") }
            func dbl(_ name: String) async -> Double? { Double(await player.property(name) ?? "") }
            let delayed = await int("vo-delayed-frame-count") ?? 0
            let dropped = await int("frame-drop-count") ?? 0
            let now = ProcessInfo.processInfo.systemUptime
            if !player.isPaused { history.append((now, delayed, dropped)) }
            history.removeAll { now - $0.t > 10 }
            var s = QualityStats()
            if let first = history.first {
                s.delayed10s = max(0, delayed - first.delayed)
                s.dropped10s = max(0, dropped - first.dropped)
            }
            s.totalDropped = dropped
            if state.interpTarget != nil {
                s.interpMs = await dbl("vf-metadata/interp/aroha-ms") ?? 0
                s.interpMode = await player.property("vf-metadata/interp/aroha-mode") ?? ""
                s.synthesized = await int("vf-metadata/interp/aroha-synth") ?? 0
            }
            s.actualFps = await dbl("estimated-vf-fps") ?? player.stats.estimatedVFFPS
            s.vo = await player.property("current-vo") ?? ""
            s.hwdec = await player.property("hwdec-current") ?? (player.video.hwdec ?? "")
            s.thermal = ProcessInfo.processInfo.thermalState
            stats = s
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

// MARK: - Modules centre config

/// Global defaults of 画质增强. Works whether or not the plugin is on.
struct QualityConfigView: View {
    private var settings: PluginSettings { QualityState.settings }

    var body: some View {
        let _ = PluginHost.shared.settingsVersion
        VStack(alignment: .leading, spacing: 14) {
            VideoConfigCard(title: "画面增强与补帧", note: "1080p 片源自动匹配修复配方并开启 2× 48fps 低功耗补帧；4K / HDR 自动原画直通。") {
                VStack(alignment: .leading, spacing: 12) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("默认画面配方").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondaryText)
                        Picker("", selection: Binding(get: { QualityState.globalTier }, set: { setGlobal("tier", $0) })) {
                            Text("自动（推荐）").tag("auto")
                            ForEach(QualityRecipes.all, id: \.id) { Text($0.label).tag($0.id) }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("VideoToolbox 补帧").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.secondaryText)
                        Picker("", selection: Binding(
                            get: { !QualityState.globalInterp ? 0 : QualityState.globalToDisplay ? 2 : 1 },
                            set: { mode in
                                settings.set("interpDisplay", mode == 2)
                                setGlobal("interp", mode != 0)
                            })) {
                            Text("关闭（原帧）").tag(0)
                            Text("双倍流畅").tag(1)
                            Text("跟随屏幕").tag(2)
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                    Toggle("播放时默认显示性能信息", isOn: Binding(
                        get: { settings.bool("hud") },
                        set: { on in
                            settings.set("hud", on)
                            QualityPlugin.live?.state.debugHud = on
                        }))
                        .tint(Theme.accent)
                        .font(.system(size: 12.5))
                    let remembered = QualityState.rememberedShowCount
                    if remembered > 0 {
                        ArohaHairline()
                        HStack {
                            Text("已为 \(remembered) 部番单独记住配方与补帧")
                                .font(.system(size: 12.5)).foregroundStyle(Theme.secondaryText)
                            Spacer()
                            Button("全部恢复默认") { QualityState.forgetAllShows() }.controlSize(.small)
                        }
                    }
                }
            }
        }
    }

    /// Writes a global default; the live player follows when no show memory is bound.
    private func setGlobal(_ key: String, _ value: Any) {
        settings.set(key, value)
        guard let live = QualityPlugin.live, live.state.currentShowKey == nil else { return }
        live.state.reloadGlobals()
    }
}

/// Card used by the video plugins' config views.
struct VideoConfigCard<Extra: View>: View {
    let title: String
    let note: String
    @ViewBuilder var extra: () -> Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(Theme.onBackground)
            Text(note).font(.system(size: 12)).lineSpacing(2.5).foregroundStyle(Theme.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            extra()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.outline, lineWidth: 1))
    }
}
