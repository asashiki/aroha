#if os(macOS)
import PlezyKit
import SwiftUI

/// The control bar's quality & VideoToolbox interpolation button: Plezy's native borderless `PlayerIconButton` look
/// opening a clean, understated dark popover with plain-Chinese explanations, recipes, and VT options.
struct ArohaQualityButton: View {
    let store: PlayerStore
    @State private var state = ArohaPlayerState.shared
    @State private var open = false

    var body: some View {
        PlayerIconButton(
            systemImage: state.compare ? "rectangle.split.2x1" : "sparkles.tv",
            label: "画质",
            value: state.qualityPillLabel,
            id: "aroha.quality",
            selected: open,
            badged: state.compare,
            tooltip: "画质：\(state.qualityPillLabel)"
        ) {
            open.toggle()
        }
        .popover(isPresented: $open, arrowEdge: .top) {
            ArohaQualityPopover()
                .playerPopover()
        }
        // Keep the floating control bar alive while the popover is open.
        .task(id: open) {
            while open, !Task.isCancelled {
                _ = store.onInput(event: InputEventPointerMove.shared)
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

private struct ArohaQualityPopover: View {
    @State private var state = ArohaPlayerState.shared

    private var isAbove1080pOrHDR: Bool {
        state.source.map { $0.isAbove1080p || $0.hdr } ?? false
    }

    private var interpDisabled: Bool {
        isAbove1080pOrHDR || state.isPreInterpolated
    }

    private var statusTag: String {
        if state.compare { return "原画对比中" }
        if state.isPreInterpolated { return "离线预补帧 · 已启用" }
        if state.tier == "auto", let s = state.source, s.isAbove1080p || s.hdr { return "原画直通" }
        if state.hasShowOverride { return "已记住本番" }
        return state.tier == "auto" ? "自动推荐" : "手动配方"
    }

    private var interpMode: Int {
        !state.interpolation ? 0 : state.interpToDisplay ? 2 : 1
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("画质与流畅度")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                if state.hasShowOverride {
                    Button("恢复全局") {
                        state.resetShowOverride()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.62))
                }
                Text(statusTag)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }

            // Concise live explanation banner
            Text(state.liveExplanation)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.86))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            // Look: one filter on top of the clarity recipe; style filters come with the 更多滤镜 module.
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("滤镜")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    if !ArohaModule.moreFilters.isOn {
                        Text("风格化滤镜可在模块「更多滤镜」开启")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.45))
                    }
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(ArohaFilters.all.filter { !$0.style || ArohaModule.moreFilters.isOn }, id: \.id) { f in
                        filterButton(f)
                    }
                }
            }

            // Shader recipe selector: full-width Auto + symmetric 2x2 grid of 4 recipes
            VStack(alignment: .leading, spacing: 6) {
                Text("清晰度（去噪 · 线条修复 · 超分）")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                recipeButton(id: "auto", name: "自动（推荐）", desc: "按片源分辨率与码率匹配配方")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(ArohaRecipes.all, id: \.id) { recipe in
                        recipeButton(id: recipe.id, name: recipe.label, desc: recipe.note)
                    }
                }
            }

            // Explicit VideoToolbox interpolation options
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("流畅度（VideoToolbox 补帧）")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    if state.isPreInterpolated {
                        Text("离线预补帧 · 已启用")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.75))
                    } else if isAbove1080pOrHDR {
                        Text("4K / HDR 片源暂不支持实时补帧")
                            .font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
                interpRow(0, title: "关闭（原帧 24fps）", subtitle: "原生帧率直通", disabled: state.isPreInterpolated)
                interpRow(1, title: "双倍流畅（24→48fps · 低功耗推荐）", subtitle: "VTLowLatency 2× 补帧", disabled: interpDisabled)
                interpRow(2, title: "跟随屏幕（24→60/120fps · 更顺滑）", subtitle: "VTFrameRateConversion 匹配刷新率", disabled: interpDisabled)
            }

            Divider().overlay(Color.white.opacity(0.10))

            HStack {
                Toggle("暂时看原画对比 (C)", isOn: $state.compare)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
                Spacer()
                Toggle("调试 HUD (I)", isOn: $state.debugHud)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 12))
            }
        }
        .padding(14)
        .frame(width: 372)
    }

    private func filterButton(_ f: ArohaFilter) -> some View {
        let selected = (state.activeFilter?.id ?? "none") == f.id && !state.compare
        return Button {
            state.filter = f.id
            state.compare = false
        } label: {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(f.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(f.note)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(
                selected ? Color.white.opacity(0.16) : Color.white.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? Color.white.opacity(0.38) : Color.white.opacity(0.10), lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(f.note)
    }

    private func recipeButton(id: String, name: String, desc: String) -> some View {
        let selected = state.tier == id && !state.compare
        return Button {
            state.tier = id
            state.compare = false
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(desc)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                selected ? Color.white.opacity(0.16) : Color.white.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? Color.white.opacity(0.38) : Color.white.opacity(0.10), lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func interpRow(_ mode: Int, title: String, subtitle: String, disabled: Bool) -> some View {
        let active = (disabled ? false : interpMode == mode) && !state.compare
        return Button {
            guard !disabled else { return }
            state.interpolation = mode != 0
            state.interpToDisplay = mode == 2
            state.compare = false
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                if active {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                active ? Color.white.opacity(0.16) : Color.white.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(active ? Color.white.opacity(0.38) : Color.white.opacity(0.10), lineWidth: 0.75)
            )
            .opacity(disabled ? 0.42 : 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }
}

/// Expanded in-player subtitle styling popover (`字幕外观…`).
struct ArohaSubtitleLayoutPopover: View {
    @State private var state = ArohaPlayerState.shared

    private static let colorPresets: [(name: String, hex: String, color: Color)] = [
        ("白", "#FFFFFFFF", .white),
        ("暖白", "#FFF5E6D3", Color(red: 0.96, green: 0.90, blue: 0.83)),
        ("淡黄", "#FFFFE98A", Color(red: 1.0, green: 0.91, blue: 0.54)),
        ("天青", "#FF8EE4FF", Color(red: 0.56, green: 0.89, blue: 1.0)),
    ]

    private static let fontChoices: [(label: String, family: String)] = [
        ("系统默认", ""),
        ("PingFang SC", "PingFang SC"),
        ("Hiragino Sans GB", "Hiragino Sans GB"),
        ("STSong", "STSong"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("字幕外观")
                    .font(.system(size: 13.5, weight: .semibold))
                Spacer()
                Button("恢复默认") {
                    state.resetSubtitleLayout()
                }
                .font(.system(size: 11.5))
                .disabled(!state.hasAnySubtitleOverride)
                .accessibilityIdentifier("aroha.sub.reset")
            }

            sliderRow("大小", value: $state.subScale, in: 0.7...1.5, step: 0.05,
                      text: String(format: "%.2f×", state.subScale), id: "aroha.sub.scale")
            sliderRow("位置", value: $state.subPos, in: 75...100, step: 1,
                      text: "\(Int(state.subPos.rounded()))", id: "aroha.sub.pos")
            sliderRow("描边", value: $state.subBorderSize, in: 0...5, step: 0.5,
                      text: String(format: "%.1f", state.subBorderSize), id: "aroha.sub.border")

            HStack(spacing: 8) {
                Text("颜色")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 44, alignment: .leading)
                HStack(spacing: 8) {
                    ForEach(Self.colorPresets, id: \.hex) { preset in
                        let selected = state.subColor.caseInsensitiveCompare(preset.hex) == .orderedSame
                        Button {
                            state.subColor = preset.hex
                        } label: {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(preset.color)
                                    .frame(width: 10, height: 10)
                                    .overlay(Circle().strokeBorder(Color.black.opacity(0.3), lineWidth: 0.5))
                                Text(preset.name)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .regular))
                                    .foregroundStyle(.white)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(selected ? Color.white.opacity(0.18) : Color.white.opacity(0.06), in: Capsule())
                            .overlay(
                                Capsule().strokeBorder(selected ? Color.white.opacity(0.42) : Color.white.opacity(0.10), lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            HStack(spacing: 8) {
                Text("字体")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.84))
                    .frame(width: 44, alignment: .leading)
                Picker("字体", selection: $state.subFont) {
                    ForEach(Self.fontChoices, id: \.family) { item in
                        Text(item.label).tag(item.family)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("aroha.sub.font")
            }
        }
        .padding(16)
        .frame(width: 332)
    }

    private func sliderRow(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>,
                           step: Double, text: String, id: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.84))
                .frame(width: 44, alignment: .leading)
            Slider(value: value, in: range, step: step)
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
            Text(text)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 48, alignment: .trailing)
        }
    }
}

/// Borderless native speed control matching Plezy's `PlayerIconButton` / `PlayerMenuButton` chrome.
struct ArohaSpeedButton: View {
    let state: PlayerUiState
    let store: PlayerStore
    private static let speeds: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]

    var body: some View {
        let current = state.customSpeed.speed
        Menu {
            Section("播放倍速") {
                ForEach(Self.speeds, id: \.self) { v in
                    Toggle(isOn: Binding(get: { abs(current - v) < 0.01 }, set: { if $0 { store.dispatch(command: PlayerCommandSetSpeed(speed: v)) } })) {
                        Text(abs(v - 1.0) < 0.01 ? "1.0×（正常）" : Self.label(v))
                    }
                }
            }
        } label: {
            Text(Self.label(current))
                .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                .foregroundStyle(Palette.onVideo)
                .frame(minWidth: PlayerMetrics.button, minHeight: PlayerMetrics.button)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PlayerPressStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip("播放倍速")
        .disabled(!state.canControl)
        .accessibilityLabel("播放倍速")
        .accessibilityValue(Self.label(current))
        .accessibilityIdentifier("aroha.speed")
    }

    private static func label(_ v: Double) -> String {
        let rounded = (v * 100).rounded() / 100
        if abs(rounded * 10 - (rounded * 10).rounded()) < 0.01 {
            return String(format: "%.1f×", rounded)
        }
        return String(format: "%.2f×", rounded)
    }
}

/// Understated monochrome translucent telemetry HUD (`I` shortcut or quality popover toggle), defaulting OFF and
/// sitting cleanly below `DesktopTitleBar`.
struct ArohaDebugHud: View {
    @State private var state = ArohaPlayerState.shared

    private var vtSummary: String {
        if state.compare { return "旁路（原画对比）" }
        if state.isPreInterpolated { return "离线预补帧 · 已启用" }
        let s = state.stats
        let modeName: String = switch s.interpMode {
        case "ll": "VTLowLatency 2×"
        case "frc": "VTFrameRateConversion"
        case "off": "已关闭"
        case "idle": "待机"
        default: state.interpTarget != nil ? "准备中" : "关闭"
        }
        let targetStr = state.interpTarget.map { String(format: "→ %.0f fps", $0) } ?? state.source.map { String(format: "%.2f fps", $0.fps) } ?? ""
        let actualStr = s.actualFps > 1 ? String(format: " · 实测 %.1f fps", s.actualFps) : ""
        let msStr = s.interpMs > 0.01 ? String(format: " · %.1f ms/对", s.interpMs) : ""
        let synthStr = s.synthesized > 0 ? " · 合成 \(s.synthesized)" : ""
        if state.interpTarget == nil && s.interpMode.isEmpty {
            return "\(state.interpNote)\(actualStr)"
        }
        return "\(modeName) \(targetStr)\(actualStr)\(msStr)\(synthStr)"
    }

    var body: some View {
        if state.debugHud {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Aroha 渲染链路监测")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Spacer(minLength: 8)
                    Text(state.stats.thermalLabel)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.white.opacity(0.7))
                }

                Divider().overlay(Color.white.opacity(0.10))

                if let s = state.source {
                    line("片源", String(format: "%d×%d · %.3f fps · %@%@%@", s.width, s.height, s.fps, s.codec,
                                         s.bitrateKbps.map { String(format: " · %.1f Mbps", $0 / 1000) } ?? "", s.hdr ? " · HDR" : ""))
                }
                line("画质链", "\(state.tierLabel)" + (state.recipeReason.isEmpty ? "" : "（\(state.recipeReason)）") + " · \(state.stats.shaderPasses) Pass")
                line("补帧", vtSummary)
                line("丢帧", "10 秒内迟到 \(state.stats.delayed10s) · 丢帧 \(state.stats.dropped10s) · 累计丢帧 \(state.stats.totalDropped)")
                line("渲染", "\(state.stats.vo.isEmpty ? "-" : state.stats.vo) · hwdec: \(state.stats.hwdec.isEmpty ? "sw" : state.stats.hwdec) · 屏幕 \(String(format: "%.0f Hz", state.displayFps))")
                line("GPU 预测", String(format: "%.0f%%（参考估算）", state.predictedLoad * 100))
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(minWidth: 300, maxWidth: 440, alignment: .leading)
            .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
            )
            .allowsHitTesting(false)
            .accessibilityIdentifier("aroha.hud")
        }
    }

    private func line(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(k)
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 56, alignment: .leading)
            Text(v)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// A short message over the video (tier changes, shortcut feedback).
struct ArohaToast: View {
    @State private var state = ArohaPlayerState.shared

    var body: some View {
        if let text = state.toast {
            Text(text)
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.62), in: Capsule())
                .background(.ultraThinMaterial, in: Capsule())
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }
}
#endif
