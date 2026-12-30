import SwiftUI
import ArohaCore
import ArohaDesign

/// 设置 → AI 服务: chosen once, used by every module that translates or recognises speech.
struct AIServiceSettings: View {
    fileprivate enum Outcome: Equatable {
        case works, missing, failed(String)
    }

    @State private var settings = AISettings.load()
    @State private var outcomes: [AIService.Use: Outcome] = [:]
    @State private var test: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 10) {
                Text("AI 服务").font(.title2.weight(.bold)).foregroundStyle(Theme.onBackground)
                Spacer()
                Button(action: runTest) {
                    if test != nil {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("测试中…")
                        }
                    } else {
                        Text("测试连接")
                    }
                }
                .disabled(test != nil || !tested.contains(where: settings.isFilledIn))
            }

            SettingsSection("文本模型 · 用于翻译字幕和弹幕") {
                AIServiceFields(use: .chat, address: $settings.address, key: $settings.key, model: $settings.chatModel,
                                isLocal: AISettings.canTranslateLocally ? $settings.isTextLocal : nil,
                                example: "模型名", outcome: outcomes[.chat])
            }
            SettingsSection("语音识别模型 · 用于把对白识别成字幕") {
                AIServiceFields(use: .speech, address: $settings.speechAddress, key: $settings.speechKey, model: $settings.speechModel,
                                isLocal: $settings.isSpeechLocal,
                                example: settings.knownSpeechModel ?? "模型名，需要能返回时间", outcome: outcomes[.speech])
            }
            SettingsSection("判断模型（Jev）· 用于听懂说法不固定的语音口令") {
                AIServiceFields(use: .decision, address: $settings.decisionAddress, key: $settings.decisionKey, model: $settings.decisionModel,
                                example: settings.knownDecisionModel ?? "模型名", outcome: outcomes[.decision])
            }
        }
        .onChange(of: settings) {
            settings.save()
            test?.cancel()
            test = nil
            outcomes = [:]
        }
        .onDisappear { test?.cancel() }
    }

    /// What this Mac does itself needs no test, nor does the decision model while it isn't used.
    private var tested: [AIService.Use] {
        (settings.isTextLocal ? [] : [.chat]) + (settings.isSpeechLocal ? [] : [.speech]) + (settings.isFilledIn(.decision) ? [.decision] : [])
    }

    private func runTest() {
        settings.save()
        outcomes = [:]
        let settings = settings, tested = tested
        test = Task {
            async let chat = tested.contains(.chat) ? Self.outcome(.chat, settings) : nil
            async let speech = tested.contains(.speech) ? Self.outcome(.speech, settings) : nil
            async let decision = tested.contains(.decision) ? Self.outcome(.decision, settings) : nil
            let found = await [AIService.Use.chat: chat, .speech: speech, .decision: decision].compactMapValues { $0 }
            guard !Task.isCancelled else { return }
            outcomes = found
            test = nil
        }
    }

    private static func outcome(_ use: AIService.Use, _ settings: AISettings) async -> Outcome {
        guard settings.isFilledIn(use) else { return .missing }
        return await AIService.shared.test(use).map(Outcome.failed) ?? .works
    }
}

/// One service: whose it is, its key and its model.
private struct AIServiceFields: View {
    /// What was filled in for a service, kept while the page is open. A key never moves on to another service.
    private struct Entry { var address: String, key: String?, model: String }
    private static let local = "local", other = "other", otherAddress = "https://"

    let use: AIService.Use
    @Binding var address: String
    @Binding var key: String?
    @Binding var model: String
    /// Whether this Mac does it itself. nil where it can't.
    var isLocal: Binding<Bool>?
    let example: String
    let outcome: AIServiceSettings.Outcome?

    @State private var entries: [String: Entry] = [:]
    @State private var models: [String] = []
    @State private var problem: String?
    @State private var search: Task<Void, Never>?

    private var providers: [AIProvider] { AIProvider.offering(use) }
    /// The service that is filled in, also while this Mac does it.
    private var service: String { AIProvider.of(address).flatMap { providers.contains($0) ? $0.id : nil } ?? Self.other }
    private var provider: String { isLocal?.wrappedValue == true ? Self.local : service }

    var body: some View {
        field("服务商") {
            // Xcode 26.3 crashes on `set: change`.
            Picker("服务商", selection: Binding(get: { provider }, set: { change(to: $0) })) {
                if isLocal != nil {
                    Text(use == .chat ? "系统翻译（免费）" : "本机识别（免费）").tag(Self.local)
                    Divider()
                }
                ForEach(providers) { Text($0.name).tag($0.id) }
                Divider()
                Text("其他（填写地址）").tag(Self.other)
            }
            .labelsHidden()
            .fixedSize()
            Spacer(minLength: 0)
        }
        ArohaHairline()
        if provider == Self.local {
            if use == .chat {
                field("语言包") {
                    Text("首次翻译时由 macOS 下载").foregroundStyle(Theme.secondaryText)
                    Spacer(minLength: 0)
                }
            } else {
                field("模型") { LocalSpeechModels() }
            }
        } else {
            online
        }
    }

    @ViewBuilder private var online: some View {
        if provider == Self.other {
            field("地址") {
                TextField("服务地址", text: Binding(get: { address }, set: { address = Self.typed($0) }), prompt: Text("https://api.example.com/v1"))
            }
            ArohaHairline()
        }
        field("密钥") { AIKeyField(key: $key, isNeeded: ![Self.other, "ollama"].contains(provider)) }
        ArohaHairline()
        field("模型", problem: failure) {
            TextField("模型", text: $model, prompt: Text(example))
            state
            picker
        }
        .onChange(of: address) { forgetModels() }
        .onChange(of: key) { forgetModels() }
        .onDisappear { search?.cancel() }
    }

    private var failure: String? {
        if case .failed(let reason) = outcome { reason } else { problem }
    }

    @ViewBuilder private var state: some View {
        switch outcome {
        case .works:
            Label("可用", systemImage: "checkmark.circle.fill")
                .font(.system(size: FontSize.body))
                .foregroundStyle(Theme.accent)
        case .missing:
            Text("未填写")
                .font(.system(size: FontSize.body))
                .foregroundStyle(Theme.tertiaryText)
        case .failed, nil:
            EmptyView()
        }
    }

    @ViewBuilder private var picker: some View {
        if search != nil {
            ProgressView().controlSize(.small)
        } else if models.isEmpty {
            Button("列出模型", action: findModels)
                .controlSize(.small)
                .help("向服务商查询可以使用的模型")
        } else {
            Menu("选择") {
                ForEach(models, id: \.self) { name in Button(name) { model = name } }
            }
            .controlSize(.small)
            .fixedSize()
        }
    }

    private func field<Field: View>(_ title: String, problem: String? = nil, @ViewBuilder _ field: () -> Field) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 12) {
                Text(title)
                    .font(.system(size: FontSize.text, weight: .medium))
                    .foregroundStyle(Theme.onBackground)
                    .frame(width: 64, alignment: .leading)
                field()
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    .font(.system(size: FontSize.text))
            }
            if let problem {
                Text(problem)
                    .font(.system(size: FontSize.footnote))
                    .foregroundStyle(Theme.error)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, 76)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
    }

    private func change(to id: String) {
        isLocal?.wrappedValue = id == Self.local
        guard id != Self.local, id != service else { return }
        entries[service] = Entry(address: address, key: key, model: model)
        let next = entries[id] ?? Entry(address: providers.first { $0.id == id }?.address ?? Self.otherAddress, key: nil, model: "")
        (address, key, model) = (next.address, next.key, next.model)
    }

    /// An empty address stands for OpenAI, so the field never gets empty. A whole address may be pasted behind what is left.
    private static func typed(_ text: String) -> String {
        if text.isEmpty { return otherAddress }
        return text.hasPrefix(otherAddress + "http") ? String(text.dropFirst(otherAddress.count)) : text
    }

    private func forgetModels() {
        search?.cancel()
        (search, models, problem) = (nil, [], nil)
    }

    private func findModels() {
        problem = nil
        search = Task {
            do {
                let found = try await AIService.shared.models(use)
                guard !Task.isCancelled else { return }
                models = found
                if found.isEmpty { problem = "服务商没有列出模型，请手动填写" }
            } catch {
                guard !Task.isCancelled else { return }
                problem = error as? AIProblem == .notFound ? "这个服务不能列出模型，请手动填写" : (error as? AIProblem ?? .unreachable).errorDescription
            }
            search = nil
        }
    }
}

/// What the models of this Mac's own recognition take up.
private struct LocalSpeechModels: View {
    @State private var size = LocalSpeech.shared.size
    @State private var problem = false

    private var words: String {
        if problem { return "没能删除，请稍后再试" }
        return size > 0 ? "已下载 " + size.formatted(.byteCount(style: .file)) : "首次识别时下载，每种语言约 40 MB"
    }

    var body: some View {
        Text(words)
            .foregroundStyle(Theme.secondaryText)
        Spacer(minLength: 0)
        if size > 0 {
            Button("删除") {
                problem = (try? LocalSpeech.shared.removeModels()) == nil
                size = LocalSpeech.shared.size
            }
            .controlSize(.small)
        }
    }
}

/// A key, hidden until asked for.
private struct AIKeyField: View {
    @Binding var key: String?
    /// Only a service of the user's own can do without.
    let isNeeded: Bool
    @State private var isShown = false

    var body: some View {
        let text = Binding(get: { key ?? "" }, set: { key = $0.isEmpty ? nil : $0 })
        let hint = Text(isNeeded ? "服务商提供的 API Key" : "没有就不填")
        HStack(spacing: 8) {
            Group {
                if isShown { TextField("密钥", text: text, prompt: hint) } else { SecureField("密钥", text: text, prompt: hint) }
            }
            Button { isShown.toggle() } label: {
                Image(systemName: isShown ? "eye.slash" : "eye")
                    .font(.system(size: FontSize.control))
                    .foregroundStyle(Theme.secondaryText)
            }
            .buttonStyle(.plain)
            .help(isShown ? "隐藏密钥" : "显示密钥")
        }
    }
}
