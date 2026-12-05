#if os(macOS)
import SwiftUI

/// The control bar's quality menu (Infuse-style: one button, the tier in a short native menu). Engineering numbers stay
/// in the debug HUD (`ArohaDebugHud`).
struct ArohaQualityButton: View {
    @State private var state = ArohaPlayerState.shared

    var body: some View {
        Menu {
            Section("画质 · 当前：\(state.tierLabel)") {
                tierToggle("auto", "自动（按片源选择）")
                ForEach(ArohaRecipes.all, id: \.id) { r in
                    tierToggle(r.id, r.label, note: r.note)
                }
                tierToggle("plezy", "手动选择着色器（高级）")
            }
            Section("补帧 · \(state.interpNote)") {
                Toggle(isOn: $state.interpolation) {
                    Text("系统补帧（跟随屏幕刷新率）")
                }
            }
            Section {
                Toggle(isOn: $state.compare) { Text("对比原画（A/B）") }
                Toggle(isOn: $state.debugHud) { Text("显示调试信息") }
            }
        } label: {
            Image(systemName: state.compare ? "rectangle.split.2x1" : "sparkles.tv")
                .font(.system(size: PlayerMetrics.icon, weight: .semibold))
                .frame(width: PlayerMetrics.button, height: PlayerMetrics.button)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(PlayerPressStyle())
        .menuIndicator(.hidden)
        .fixedSize()
        .tooltip("画质：\(state.tierLabel)")
        .accessibilityLabel("画质")
        .accessibilityValue(state.tierLabel)
        .accessibilityIdentifier("aroha.quality")
    }

    private func tierToggle(_ id: String, _ title: String, note: String? = nil) -> some View {
        Toggle(isOn: Binding(get: { state.tier == id }, set: { if $0 { state.tier = id; state.compare = false } })) {
            Text(title)
            if let note { Text(note) }
        }
    }
}

/// Engineering numbers, only when asked for (`ArohaPlayerState.debugHud`): top leading, under the title row.
struct ArohaDebugHud: View {
    @State private var state = ArohaPlayerState.shared

    var body: some View {
        if state.debugHud {
            VStack(alignment: .leading, spacing: 3) {
                if let s = state.source {
                    line("片源", String(format: "%d×%d · %.3f fps · %@%@%@", s.width, s.height, s.fps, s.codec,
                                         s.bitrateKbps.map { String(format: " · %.1f Mbps", $0 / 1000) } ?? "", s.hdr ? " · HDR" : ""))
                }
                line("画质", "\(state.tierLabel)" + (state.recipeReason.isEmpty ? "" : "（\(state.recipeReason)）"))
                line("Pass", "\(state.stats.shaderPasses) 个着色器")
                line("补帧", state.interpNote + (state.stats.interpMode.isEmpty ? "" : " · \(state.stats.interpMode) · \(String(format: "%.1f", state.stats.interpMs)) ms/对 · 合成 \(state.stats.synthesized)"))
                line("屏幕", String(format: "%.2f Hz", state.displayFps))
                line("GPU 预测", String(format: "%.0f%%（≤70%% 宽裕，>92%% 会掉帧）", state.predictedLoad * 100))
                line("10 秒内", "迟到 \(state.stats.delayed10s) · 丢帧 \(state.stats.dropped10s)")
                line("输出", "\(state.stats.vo) · 硬解 \(state.stats.hwdec)")
            }
            .font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(.white)
            .padding(10)
            .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityIdentifier("aroha.hud")
        }
    }

    private func line(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(k).foregroundStyle(.white.opacity(0.6)).frame(width: 64, alignment: .leading)
            Text(v)
        }
    }
}

/// A short message over the video (tier changes, interpolation turning itself off).
struct ArohaToast: View {
    @State private var state = ArohaPlayerState.shared

    var body: some View {
        if let text = state.toast {
            Text(text)
                .font(.callout.weight(.medium))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.black.opacity(0.6), in: Capsule())
                .transition(.opacity)
                .allowsHitTesting(false)
        }
    }
}
#endif
