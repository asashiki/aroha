import ArohaCore
import ArohaDesign
import SwiftUI

extension AIService.Use {
    var title: String {
        switch self {
        case .chat: "文本模型"
        case .speech: "语音识别模型"
        case .decision: "判断模型"
        }
    }
}

/// One AI service: whose it is, its key and its model. As in the settings of the Mac.
struct ServiceOptions: View {
    private static let local = "local"

    let use: AIService.Use
    @State private var settings = AISettings.load()
    @State private var drafts = AIServiceDrafts()
    @State private var models: [String] = []
    @State private var note: (text: String, isGood: Bool)?
    @State private var task: Task<Void, Never>?

    private var isLocal: Bool { use == .chat && settings.isTextLocal }
    private var provider: String { isLocal ? Self.local : AIServiceDrafts.id(of: settings[use].address, for: use) }

    var body: some View {
        let offered = AIProvider.offering(use).map { (value: $0.id, name: $0.name) } + [(value: AIServiceDrafts.other, name: "其他（填写地址）")]
        let free = use == .chat && AISettings.canTranslateLocally ? [(value: Self.local, name: "系统翻译（免费）")] : []
        VStack(alignment: .leading, spacing: 12) {
            OptionBox {
                OptionMenu(title: "服务商", note: isLocal ? "第一次翻译时，系统会问要不要下载语言包" : nil, choices: free + offered,
                           chosen: Binding(get: { provider }, set: { change(to: $0) }))
                if !isLocal { fields }
            }
            if !isLocal {
                OptionBox {
                    OptionButton(title: "列出模型") { run(list) }
                    OptionLine()
                    OptionButton(title: "测试连接") { run(test) }
                }
                .disabled(task != nil).opacity(task == nil ? 1 : 0.5)
                if let note { Text(note.text).font(.system(size: 14)).foregroundStyle(note.isGood ? Theme.Panel.text : Theme.warning).padding(.horizontal, 6) }
            }
        }
        .onChange(of: settings) { old, new in
            if old[use].address != new[use].address || old[use].key != new[use].key { models = [] }
            stop()
        }
        .onDisappear(perform: stop)
    }

    @ViewBuilder private var fields: some View {
        let service = settings[use]
        if provider == AIServiceDrafts.other {
            OptionLine()
            TypedRow(title: "地址", hint: "https://api.example.com/v1", kept: service.address) { text in put { $0[use].address = AIServiceDrafts.address(typed: text) } }
        }
        OptionLine()
        TypedRow(title: "密钥", hint: service.key == nil ? "服务商提供的 API Key" : "已保存，输入新的来替换", kept: "", isSecret: true) { text in
            if !text.isEmpty { put { $0[use].key = text } }
        }
        OptionLine()
        TypedRow(title: "模型", hint: (use == .speech ? settings.knownSpeechModel : nil) ?? "模型名", kept: service.model) { text in put { $0[use].model = text } }
        if !models.isEmpty {
            OptionLine()
            OptionMenu(title: "从列表里选", choices: models.map { (value: $0, name: $0) },
                       chosen: Binding(get: { settings[use].model }, set: { name in put { $0[use].model = name } }))
        }
    }

    /// Stored at once: the panel may be on its way out.
    private func put(_ change: (inout AISettings) -> Void) {
        var next = settings
        change(&next)
        next.save()
        settings = next
    }

    private func change(to id: String) {
        put {
            if use == .chat { $0.isTextLocal = id == Self.local }
            if id != Self.local { drafts.change(&$0[use], to: id, for: use) }
        }
    }

    private func stop() {
        task?.cancel()
        (task, note) = (nil, nil)
    }

    /// What is still being typed is stored first, which takes until the keyboard is told to go.
    private func run(_ work: @escaping () async -> Void) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            stop()
            task = Task {
                await work()
                if !Task.isCancelled { task = nil }
            }
        }
    }

    private func list() async {
        do {
            let found = try await AIService.shared.models(use)
            guard !Task.isCancelled else { return }
            models = found
            if found.isEmpty { note = ("服务商没有列出模型，请手动填写", false) }
        } catch {
            guard !Task.isCancelled else { return }
            note = (error as? AIProblem == .notFound ? "这个服务不能列出模型，请手动填写" : (error as? AIProblem ?? .unreachable).errorDescription ?? "", false)
        }
    }

    private func test() async {
        guard settings.isFilledIn(use) else { return note = ("还没填完", false) }
        let problem = await AIService.shared.test(use)
        if !Task.isCancelled { note = problem.map { ($0, false) } ?? ("可以用", true) }
    }
}
