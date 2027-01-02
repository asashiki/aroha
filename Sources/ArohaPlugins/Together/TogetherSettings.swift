import SwiftUI
import ArohaCore
import ArohaDesign
import ArohaPluginSDK
import ArohaTogether

/// The module's settings.
struct TogetherSettingsView: View {
    @State private var ducking = TogetherVoice.ducking
    @State private var microphoneID = TogetherVoice.microphoneID
    @State private var microphones: [TogetherVoice.Device] = []
    @State private var outputs: [TogetherVoice.Output] = []

    var body: some View {
        let room = TogetherRoom.shared
        let _ = PluginHost.shared.settingsVersion
        TogetherSettingsForm(
            server: room.server,
            saveServer: { room.server = $0 },
            ducking: Binding(get: { ducking }, set: { ducking = $0; TogetherVoice.ducking = $0 }),
            microphoneID: Binding(get: { microphoneID }, set: { microphoneID = $0; TogetherVoice.microphoneID = $0 }),
            microphones: microphones,
            name: room.name,
            saveName: { room.name = $0 },
            outputs: outputs,
            setOutput: {
                TogetherVoice.setOutput($0, isHeadphones: $1)
                outputs = TogetherVoice.outputs
            })
            .onAppear {
                microphones = TogetherVoice.microphones()
                outputs = TogetherVoice.outputs
            }
    }
}

enum TogetherServerAddress {
    /// Empty means the default server.
    static func isValid(_ text: String) -> Bool {
        let host = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return host.isEmpty || WatchInvite(host: host) != nil
    }
}

struct TogetherSettingsForm: View {
    var server = ""
    var saveServer: (String) -> Void = { _ in }
    var ducking: Binding<TogetherVoice.Ducking> = .constant(.light)
    var microphoneID: Binding<String?> = .constant(nil)
    var microphones: [TogetherVoice.Device] = []
    var name = ""
    var saveName: (String) -> Void = { _ in }
    var outputs: [TogetherVoice.Output] = []
    var setOutput: (String, Bool) -> Void = { _, _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            list
            Text("连麦时，朋友能看到你的 IP 地址。").font(.system(size: FontSize.footnote)).foregroundStyle(Theme.tertiaryText)
        }
    }

    private var list: some View {
        ArohaListBox {
            TogetherTextRow(title: "服务器地址", placeholder: WatchInvite.defaultHost, value: server,
                            error: { TogetherServerAddress.isValid($0) ? nil : "地址写错了，比如 nas.example.com:8080" },
                            save: saveServer)
            ArohaHairline()
            row("朋友说话时压低影片") {
                ArohaSegmentedPicker(options: [(TogetherVoice.Ducking.off, "关"), (.light, "轻"), (.strong, "强")], selection: ducking)
            }
            ArohaHairline()
            row("麦克风") {
                Picker("麦克风", selection: Binding(
                    // A device that is gone counts as automatic.
                    get: { microphones.contains { $0.id == microphoneID.wrappedValue } ? microphoneID.wrappedValue : nil },
                    set: { microphoneID.wrappedValue = $0 })) {
                    Text("自动").tag(String?.none)
                    ForEach(microphones) { Text($0.name).tag(String?.some($0.id)) }
                }
                .labelsHidden()
                .fixedSize()
            }
            ArohaHairline()
            TogetherTextRow(title: "朋友看到的名字", placeholder: "名字", value: name,
                            // An empty name is not saved; the old one stays.
                            save: { if !$0.isEmpty { saveName($0) } })
            ForEach(outputs) { output in
                ArohaHairline()
                row(output.name) {
                    ArohaSegmentedPicker(options: [(true, "耳机"), (false, "音箱")],
                                         selection: Binding(get: { output.isHeadphones }, set: { setOutput(output.id, $0) }))
                }
            }
        }
    }

    private func row(_ title: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground).lineLimit(1)
            Spacer(minLength: 0)
            control()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// A field that saves when editing ends, never a half-typed or wrong value.
private struct TogetherTextRow: View {
    let title: String
    let placeholder: String
    let value: String
    var error: (String) -> String? = { _ in nil }
    let save: (String) -> Void
    @State private var draft: String?
    @FocusState private var isFocused: Bool

    var body: some View {
        let text = draft ?? value
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: FontSize.text, weight: .medium)).foregroundStyle(Theme.onBackground)
            TextField(placeholder, text: Binding(get: { text }, set: { draft = $0 }))
                .textFieldStyle(.roundedBorder)
                .focused($isFocused)
                .onSubmit(commit)
                .onChange(of: isFocused) { if !isFocused { commit() } }
                .onDisappear(perform: commit)
                .accessibilityLabel(title)
            if let message = error(text) {
                Text(message).font(.system(size: FontSize.footnote)).foregroundStyle(Theme.error)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private func commit() {
        guard let typed = draft?.trimmingCharacters(in: .whitespacesAndNewlines), error(typed) == nil else { return }
        if typed != value { save(typed) }
        draft = nil
    }
}
