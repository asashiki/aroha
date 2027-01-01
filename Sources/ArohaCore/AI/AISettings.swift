import Foundation

/// What the user chose: one service for text, one for speech, one for decisions. The addresses and models are ordinary
/// settings; the keys are only in `Credentials`.
public struct AISettings: Sendable, Equatable {
    /// Text is translated by macOS itself. As with speech, the service below is kept.
    public var isTextLocal = false
    public var address = ""
    public var key: String?
    public var chatModel = ""
    /// Speech is recognised on this Mac. The service below is kept for when it is chosen again.
    public var isSpeechLocal = false
    public var speechAddress = ""
    public var speechKey: String?
    public var speechModel = ""
    /// Jev or another decision model, for spoken commands in free words.
    public var decisionAddress = AIProvider.typeSafe.address
    public var decisionKey: String?
    public var decisionModel = ""

    public init() {}

    #if os(macOS)
    /// Whether the app has an engine for speech.
    public static let canTranscribeLocally = true
    #else
    public static let canTranscribeLocally = false
    #endif
    /// Whether this system can translate.
    public static var canTranslateLocally: Bool { if #available(macOS 15, iOS 18, *) { true } else { false } }

    private static let keyName = "ai.key", speechKeyName = "ai.speechKey", decisionKeyName = "ai.decisionKey"

    public static func load() -> AISettings {
        var settings = AISettings()
        settings.address = Settings.string(.aiAddress, default: "")
        settings.chatModel = Settings.string(.aiChatModel, default: "")
        settings.speechModel = Settings.string(.aiSpeechModel, default: "")
        settings.key = Credentials.secret(keyName)
        settings.decisionAddress = Settings.string(.aiDecisionAddress, default: AIProvider.typeSafe.address)
        settings.decisionModel = Settings.string(.aiDecisionModel, default: "")
        settings.decisionKey = Credentials.secret(decisionKeyName)
        if Settings.bool(.aiSeparateSpeech, default: false) {
            settings.speechAddress = Settings.string(.aiSpeechAddress, default: "")
            settings.speechKey = Credentials.secret(speechKeyName)
        } else {
            // Aroha 2.3.0 used one address and key for both unless told otherwise.
            (settings.speechAddress, settings.speechKey) = (settings.address, settings.key)
        }
        // Whoever had filled in a service keeps it.
        settings.isTextLocal = canTranslateLocally && Settings.bool(.aiLocalText, default: settings.endpoint(.chat) == nil)
        settings.isSpeechLocal = canTranscribeLocally && Settings.bool(.aiLocalSpeech, default: settings.endpoint(.speech) == nil)
        return settings
    }

    public func save() {
        Settings.set(.aiAddress, Self.withoutAccount(address))
        Settings.set(.aiChatModel, chatModel)
        Settings.set(.aiSpeechModel, speechModel)
        Settings.set(.aiSeparateSpeech, true)
        Settings.set(.aiLocalText, isTextLocal)
        Settings.set(.aiLocalSpeech, isSpeechLocal)
        Settings.set(.aiSpeechAddress, Self.withoutAccount(speechAddress))
        Settings.set(.aiDecisionAddress, Self.withoutAccount(decisionAddress))
        Settings.set(.aiDecisionModel, decisionModel)
        for (name, key) in [(Self.keyName, key), (Self.speechKeyName, speechKey), (Self.decisionKeyName, decisionKey)] {
            let key = key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if key != Credentials.secret(name) ?? "" { Credentials.setSecret(name, key.isEmpty ? nil : key) }
        }
    }

    /// Settings are exported as they are: a password or key typed into the address must not get there. What can't be told
    /// apart from one is not stored; "https://" takes its place, because nothing at all would mean OpenAI.
    private static func withoutAccount(_ typed: String) -> String {
        guard typed.contains(/[@?#]/) else { return typed }
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines), scheme = "https://"
        let isWhole = text.prefixMatch(of: /[A-Za-z][A-Za-z0-9+.\-]*:\/\//) != nil
        guard var parts = URLComponents(string: isWhole ? text : scheme + text) else { return scheme }
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        guard let clean = parts.string, !clean.contains("@"), base(clean) != nil else { return scheme }
        return isWhole ? clean : String(clean.dropFirst(scheme.count))
    }

    /// Whether `use` can be asked of `AIService`. Chat can't while macOS translates.
    public func isFilledIn(_ use: AIService.Use) -> Bool {
        switch use {
        case .chat: !isTextLocal && endpoint(.chat) != nil
        case .speech: isSpeechLocal || endpoint(.speech) != nil
        case .decision: endpoint(.decision) != nil
        }
    }

    /// The speech model that is used when none is typed in. nil: only the user knows what this service calls its own.
    public var knownSpeechModel: String? { AIProvider.of(speechAddress)?.speechModel }
    /// The same for decisions.
    public var knownDecisionModel: String? { AIProvider.of(decisionAddress)?.decisionModel }

    /// What is filled in for one use.
    public struct Service: Sendable, Equatable {
        public var address: String, key: String?, model: String
        public init(address: String, key: String?, model: String) { self.address = address; self.key = key; self.model = model }
    }

    public subscript(use: AIService.Use) -> Service {
        get {
            let typed = typed(use)
            return Service(address: typed.address, key: typed.key, model: typed.model)
        }
        set {
            switch use {
            case .chat: (address, key, chatModel) = (newValue.address, newValue.key, newValue.model)
            case .speech: (speechAddress, speechKey, speechModel) = (newValue.address, newValue.key, newValue.model)
            case .decision: (decisionAddress, decisionKey, decisionModel) = (newValue.address, newValue.key, newValue.model)
            }
        }
    }

    private func typed(_ use: AIService.Use) -> (address: String, key: String?, model: String, known: String?) {
        switch use {
        case .chat: (address, key, chatModel, nil)
        case .speech: (speechAddress, speechKey, speechModel, knownSpeechModel)
        case .decision: (decisionAddress, decisionKey, decisionModel, knownDecisionModel)
        }
    }

    /// Where a request goes, nil while something is missing.
    func endpoint(_ use: AIService.Use) -> AIEndpoint? {
        let typed = typed(use)
        var model = typed.model.trimmingCharacters(in: .whitespacesAndNewlines)
        if model.isEmpty { model = typed.known ?? "" }
        return model.isEmpty ? nil : service(use, model: model)
    }

    /// The service itself, whatever the model.
    func service(_ use: AIService.Use, model: String = "") -> AIEndpoint? {
        let typed = typed(use), address = typed.address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let base = Self.base(address.isEmpty ? AIProvider.openAI.address : address) else { return nil }
        let key = typed.key?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // A service at home often has none.
        if key.isEmpty, ["api.openai.com", "api.typesafe.ai"].contains(base.host) { return nil }
        // It becomes a header.
        guard key.utf8.allSatisfy({ (0x21...0x7E).contains($0) }) else { return nil }
        return AIEndpoint(base: base, key: key.isEmpty ? nil : key, model: model)
    }

    /// The address up to and including the version: "api.example.com" → "https://api.example.com/v1". Also takes the
    /// address of one of the calls, as documentation often prints it.
    static func base(_ typed: String) -> URL? {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") {
            guard text.range(of: "^https?[:/]", options: [.regularExpression, .caseInsensitive]) == nil else { return nil }
            text = (isNearby(text) ? "http://" : "https://") + text
        }
        guard var parts = URLComponents(string: text), let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = parts.host?.lowercased(), !host.isEmpty else { return nil }
        parts.scheme = scheme
        parts.host = host
        parts.user = nil
        parts.password = nil
        parts.query = nil
        parts.fragment = nil
        func trim() { while parts.path.hasSuffix("/") { parts.path.removeLast() } }
        trim()
        let calls = ["/chat/completions", "/audio/transcriptions", "/systemone", "/decisions", "/models"]
        for call in calls where parts.path.hasSuffix(call) { parts.path.removeLast(call.count) }
        trim()
        if !parts.path.split(separator: "/").contains(where: { $0.contains(/^v\d/) }) { parts.path += "/v1" }
        return parts.url
    }

    /// On this Mac or in the local network, where nobody has a certificate.
    private static func isNearby(_ text: String) -> Bool {
        let host = text.prefix { $0 != "/" && $0 != ":" }.lowercased()
        return host == "localhost" || host.hasSuffix(".local") || !host.contains(".") || host.contains(/^\d+\.\d+\.\d+\.\d+$/)
    }
}

struct AIEndpoint: Hashable, Sendable {
    let base: URL
    let key: String?
    let model: String

    func request(_ path: String, timeout: Double) -> URLRequest {
        var request = URLRequest(url: base.appendingPathComponent(path), timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue(ArohaClientInfo.userAgent, forHTTPHeaderField: "User-Agent")
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        return request
    }
}

/// 16-bit mono sound at 16 kHz, what speech models work with inside.
public enum WaveFile {
    public static let rate = 16_000

    public static func data(_ samples: [Int16]) -> Data {
        let bytes = UInt32(samples.count * 2)
        var data = Data(capacity: 44 + samples.count * 2)
        func add<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data += Data("RIFF".utf8)
        add(36 + bytes)
        data += Data("WAVEfmt ".utf8)
        add(UInt32(16))
        add(UInt16(1)) // PCM
        add(UInt16(1)) // channels
        add(UInt32(rate))
        add(UInt32(rate * 2))
        add(UInt16(2))
        add(UInt16(16))
        data += Data("data".utf8)
        add(bytes)
        // Every Mac is little-endian.
        samples.withUnsafeBytes { data.append(contentsOf: $0) }
        return data
    }
}
