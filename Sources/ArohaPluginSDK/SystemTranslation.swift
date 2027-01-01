import NaturalLanguage
import Observation
import SwiftUI
// Its session isn't marked as sendable; it is used by one task only.
@preconcurrency import Translation
import ArohaCore

/// The translation that is part of macOS 15, iOS 18 and later: free, and the text stays on this device.
///
/// The system hands out its session only to a view in a window, which also shows the question whether to download a language.
/// So requests wait here, and `SystemTranslationHost` works them off one after the other.
@MainActor @Observable
final class SystemTranslation {
    static let shared = SystemTranslation()

    struct Request: Identifiable {
        let id = UUID()
        let texts: [String]
        let from: String
        let to: String
        fileprivate let done: CheckedContinuation<[String], any Error>
    }

    /// The first one is being worked on.
    private(set) var requests: [Request] = []

    /// `texts` in `to`, in the same order.
    func translate(_ texts: [String], from: String, to: String) async throws -> [String] {
        guard #available(macOS 15, iOS 18, *) else {
            #if os(macOS)
            throw ScriptLibrary.Failure("系统翻译需要 macOS 15 或更新的版本")
            #else
            throw ScriptLibrary.Failure("系统翻译需要 iOS 18 或更新的版本")
            #endif
        }
        let status = await LanguageAvailability().status(from: .init(identifier: from), to: .init(identifier: to))
        guard status != .unsupported else { throw ScriptLibrary.Failure("系统翻译不支持这两种语言，请到「设置 → AI 服务」换一个文本模型") }
        let id = Place()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { done in
                guard !Task.isCancelled else { return done.resume(throwing: CancellationError()) }
                let request = Request(texts: texts, from: from, to: to, done: done)
                id.value = request.id
                requests.append(request)
            }
        } onCancel: {
            Task { @MainActor in if let id = id.value { self.end(id, .failure(CancellationError())) } }
        }
    }

    /// Only the first answer to a request counts.
    fileprivate func end(_ id: UUID, _ result: Result<[String], any Error>) {
        guard let index = requests.firstIndex(where: { $0.id == id }) else { return }
        requests.remove(at: index).done.resume(with: result)
    }

    /// The language most of `text` is in, as the system names it. nil: can't be told.
    nonisolated static func language(of text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        guard let found = recognizer.dominantLanguage, found != .undetermined else { return nil }
        return found.rawValue
    }

    /// Set and read on the main actor only.
    private final class Place: @unchecked Sendable { var value: UUID? }
}

/// Belongs in one window at a time: the film's while one plays, else the one with the pages.
public struct SystemTranslationHost: View {
    public init() {}

    public var body: some View {
        if #available(macOS 15, iOS 18, *), let request = SystemTranslation.shared.requests.first {
            Color.clear
                .translationTask(source: .init(identifier: request.from), target: .init(identifier: request.to)) { session in
                    await Self.answer(request, session)
                }
                .id(request.id)
        }
    }

    @available(macOS 15, iOS 18, *) @MainActor
    private static func answer(_ request: SystemTranslation.Request, _ session: TranslationSession) async {
        do {
            SystemTranslation.shared.end(request.id, .success(try await translations(of: request.texts, session)))
        } catch {
            if error is CancellationError { return SystemTranslation.shared.end(request.id, .failure(error)) }
            Log.warn("ai", "system translation: \(error)")
            let isMissing = await LanguageAvailability().status(from: .init(identifier: request.from), to: .init(identifier: request.to)) != .installed
            SystemTranslation.shared.end(request.id, .failure(ScriptLibrary.Failure(isMissing ? "语言包还没有下载，下载好后再试一次" : "系统翻译没有完成，请再试一次")))
        }
    }

    /// Not on the main actor: neither the session nor its requests may be handed from one to the other.
    @available(macOS 15, iOS 18, *)
    nonisolated private static func translations(of texts: [String], _ session: TranslationSession) async throws -> [String] {
        // Asks the user when a language isn't there yet.
        try await session.prepareTranslation()
        return try await session.translations(from: texts.map { .init(sourceText: $0) }).map(\.targetText)
    }
}
