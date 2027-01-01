import Foundation

/// A service whose address the settings know. For text and speech all of them take OpenAI's requests; only the address
/// differs. Decision models such as Jev have a request of their own (System One).
public struct AIProvider: Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let address: String
    /// Its model that returns times, which subtitles need. nil: it has none.
    public let speechModel: String?
    /// Its name for the newest Jev. nil: it has none.
    public let decisionModel: String?
    /// Only the one at home does without.
    public var needsKey: Bool { id != "ollama" }

    private init(_ id: String, _ name: String, _ address: String, speech: String? = nil, decision: String? = nil) {
        self.id = id; self.name = name; self.address = address; speechModel = speech; decisionModel = decision
    }

    public static let openAI = AIProvider("openai", "OpenAI", "https://api.openai.com/v1", speech: "whisper-1")
    /// Only makes decisions, so it is not among `all`.
    public static let typeSafe = AIProvider("typesafe", "TypeSafe（Jev 官方）", "https://api.typesafe.ai/v1", decision: "jev-latest")

    public static let all = [
        openAI,
        AIProvider("anthropic", "Anthropic（Claude）", "https://api.anthropic.com/v1"),
        AIProvider("gemini", "Google Gemini", "https://generativelanguage.googleapis.com/v1beta/openai"),
        AIProvider("deepseek", "DeepSeek", "https://api.deepseek.com/v1"),
        AIProvider("qwen", "通义千问（阿里云百炼）", "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        AIProvider("kimi", "Kimi（月之暗面）", "https://api.moonshot.cn/v1"),
        AIProvider("glm", "智谱 GLM", "https://open.bigmodel.cn/api/paas/v4"),
        AIProvider("doubao", "豆包（火山方舟）", "https://ark.cn-beijing.volces.com/api/v3"),
        AIProvider("hunyuan", "腾讯混元", "https://api.hunyuan.cloud.tencent.com/v1"),
        AIProvider("minimax", "MiniMax", "https://api.minimaxi.com/v1"),
        AIProvider("siliconflow", "硅基流动", "https://api.siliconflow.cn/v1"),
        AIProvider("openrouter", "OpenRouter", "https://openrouter.ai/api/v1", decision: "~typesafe/jev-latest"),
        AIProvider("xai", "xAI（Grok）", "https://api.x.ai/v1"),
        AIProvider("groq", "Groq", "https://api.groq.com/openai/v1", speech: "whisper-large-v3"),
        AIProvider("ollama", "Ollama（本机）", "http://localhost:11434/v1"),
    ]

    public static func offering(_ use: AIService.Use) -> [AIProvider] {
        switch use {
        case .chat: all
        case .speech: all.filter { $0.speechModel != nil }
        case .decision: [typeSafe] + all.filter { $0.decisionModel != nil }
        }
    }

    /// Whose address this is, nil for any other service. Nothing typed in stands for OpenAI.
    public static func of(_ address: String) -> AIProvider? {
        let typed = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { return openAI }
        guard let base = AISettings.base(typed) else { return nil }
        return (all + [typeSafe]).first { $0.address == base.absoluteString }
    }
}

/// What was filled in for each service, while the page with them is open. A key never moves on to another service.
public struct AIServiceDrafts {
    public static let other = "other"
    private static let otherAddress = "https://"
    private var kept: [String: AISettings.Service] = [:]

    public init() {}

    /// The service behind an address, `other` for one that isn't in the list.
    public static func id(of address: String, for use: AIService.Use) -> String {
        AIProvider.of(address).flatMap { AIProvider.offering(use).contains($0) ? $0.id : nil } ?? other
    }

    public mutating func change(_ service: inout AISettings.Service, to id: String, for use: AIService.Use) {
        let current = Self.id(of: service.address, for: use)
        guard id != current else { return }
        kept[current] = service
        service = kept[id] ?? .init(address: AIProvider.offering(use).first { $0.id == id }?.address ?? Self.otherAddress, key: nil, model: "")
    }

    /// An empty address stands for OpenAI, so the field never gets empty. A whole address may be pasted behind what is left.
    public static func address(typed text: String) -> String {
        if text.isEmpty { return otherAddress }
        return text.hasPrefix(otherAddress + "http") ? String(text.dropFirst(otherAddress.count)) : text
    }
}
