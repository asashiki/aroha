import SwiftUI
import AppKit
import ArohaCore
import ArohaDesign
import ArohaPlayer
import ArohaPluginSDK

/// The module's settings: whether it listens, what it heard, what can be said, and Jev.
struct VoiceCommandsSettingsView: View {
    @State private var key = ""

    var body: some View {
        let commands = VoiceCommands.shared
        VStack(alignment: .leading, spacing: 14) {
            ArohaListBox {
                row("状态", status(commands.state)) { button(commands.state) }
                ArohaHairline()
                row("可以说", Self.examples) { EmptyView() }
            }
            if !commands.heard.isEmpty {
                ArohaListBox {
                    ForEach(commands.heard) { heard in
                        if heard.id != commands.heard.first?.id { ArohaHairline() }
                        row(heard.text, heard.result) {
                            if heard.isDone { Image(systemName: "checkmark").foregroundStyle(Theme.accent).accessibilityLabel("已执行") }
                        }
                    }
                }
            }
            ArohaListBox {
                row("说法不固定时问 Jev", "没有对上口令时，把识别出的文字发给 OpenRouter 上的 Jev 判断，费用由 OpenRouter 收取。只发文字，不发声音。换集和关闭不经过它") {
                    Toggle("说法不固定时问 Jev", isOn: Binding(get: { VoiceCommands.usesJev }, set: { VoiceCommands.usesJev = $0 }))
                        .toggleStyle(.switch)
                        .tint(Theme.accent)
                        .labelsHidden()
                        .controlSize(.small)
                }
                if VoiceCommands.usesJev {
                    ArohaHairline()
                    row("OpenRouter 密钥", VoiceCommands.ownKey != nil ? "已保存在这台 Mac 上"
                        : VoiceCommands.sharedKey != nil ? "正在使用 AI 服务里 OpenRouter 的密钥" : "还没有填写") {
                        SecureField("粘贴密钥，按回车保存", text: $key)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .onSubmit(save)
                    }
                }
            }
        }
    }

    private func save() {
        let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
        VoiceCommands.ownKey = text.isEmpty ? nil : text
        key = ""
        PluginHost.shared.toast = text.isEmpty ? "已清除" : "已保存"
    }

    /// One phrase of each action that is there right now.
    private static var examples: String {
        PlayerActions.shared.list.compactMap { $0.phrases.first?.text }.map { "「\($0)」" }.joined() + "等。「快进三十秒」「跳到十分钟」里的数字可以换"
    }

    private func status(_ state: VoiceCommands.State) -> String {
        switch state {
        case .off: "已关闭"
        case .waiting: "播放影片时开始听"
        case .preparing:
            AIService.shared.speechDownload.map { "正在下载中文识别模型，\(Int($0 * 100))%" } ?? "正在准备"
        case .listening: "正在听"
        case .inRoom: "一起看时暂停，麦克风留给朋友"
        case .denied: "没有麦克风权限，请在系统设置里允许 Aroha 使用麦克风"
        case .failed(let reason): reason
        }
    }

    @ViewBuilder private func button(_ state: VoiceCommands.State) -> some View {
        switch state {
        case .denied:
            HStack(spacing: 8) {
                ArohaPill("打开设置") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") { NSWorkspace.shared.open(url) }
                }
                ArohaPill("重试") { VoiceCommands.shared.retry() }
            }
        case .failed: ArohaPill("重试") { VoiceCommands.shared.retry() }
        default: EmptyView()
        }
    }

    private func row(_ title: String, _ help: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
                Text(help).font(.system(size: FontSize.footnote)).foregroundStyle(Theme.tertiaryText).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}
