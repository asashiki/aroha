import SwiftUI
import Observation
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

public extension BuiltinPlugins {
    /// These were on by default, 弹幕 up to 2.4 and the others up to 2.3. Call before anything else in the app runs.
    @MainActor @discardableResult
    static func settleDefaults(_ defaults: UserDefaults = .standard, domain: String = Bundle.main.bundleIdentifier ?? "",
                               support: URL = ArohaPaths.appSupport) -> ModuleDefaults.User {
        ModuleDefaults.settle(keepingOn: [QualityPlugin.id, BangumiPlugin.manifest.id], later: [DanmakuPlugin.manifest.id],
                              defaults: defaults, domain: domain, support: support)
    }
}

/// Tells new users once, at their first video, that 超分与补帧 exists.
@MainActor @Observable
final class QualityHint {
    static let shared = QualityHint()
    static let shownKey = "modules.qualityHintShown"

    private(set) var isVisible = false
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Whoever has used the switch already knows the module.
    private var isDue: Bool {
        ModuleDefaults.isNewUser(defaults) && !defaults.bool(forKey: Self.shownKey)
            && !ModuleDefaults.hasChoice(QualityPlugin.id, defaults)
    }

    func videoChanged(isPlaying: Bool, isOpen: Bool) {
        if !isOpen {
            isVisible = false
        } else if isPlaying, !isVisible, isDue {
            defaults.set(true, forKey: Self.shownKey)
            isVisible = true
        }
    }

    func dismiss() { isVisible = false }
}

struct QualityHintView: View {
    private struct Video: Equatable { let isPlaying, isOpen: Bool }

    var body: some View {
        let hint = QualityHint.shared
        let model = PlayerModel.shared
        let isVideo = model.isActive && !model.isAudioOnly
        VStack {
            if hint.isVisible {
                card(hint, model).transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        // Below the title bar, the short messages and the room's notices, away from the controls at the bottom.
        .padding(.top, 140)
        .animation(Motion.chrome, value: hint.isVisible)
        .onChange(of: Video(isPlaying: isVideo && model.phase == .playing, isOpen: isVideo), initial: true) { _, video in
            hint.videoChanged(isPlaying: video.isPlaying, isOpen: video.isOpen)
        }
        .task(id: hint.isVisible) {
            guard hint.isVisible else { return }
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { hint.dismiss() }
        }
    }

    private func card(_ hint: QualityHint, _ model: PlayerModel) -> some View {
        HStack(spacing: 12) {
            Text("可以打开超分与补帧，让动漫画面更清晰、更流畅。")
                .font(.system(size: FontSize.text))
            Button {
                hint.dismiss()
                PluginHost.shared.setEnabled(QualityPlugin.id, true)
                model.osdMessage = "已打开超分与补帧"
            } label: {
                Text("打开")
                    .font(.system(size: FontSize.text, weight: .semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Theme.Panel.ink.opacity(0.16), in: Capsule())
                    .contentShape(Capsule())
            }
            Button { hint.dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: FontSize.caption, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .help("关闭")
            .accessibilityLabel("关闭")
        }
        .buttonStyle(.plain)
        .focusable(false)
        .foregroundStyle(Theme.Panel.text)
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.vertical, 9)
        .frostedPanel(cornerRadius: Radius.medium)
    }
}
