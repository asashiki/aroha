#if os(macOS)
import CTinyASR
import Foundation

/// Recognises single short utterances on this Mac, with the model kept in memory between them. Chinese only, as are the
/// phrases of the actions.
public actor CommandSpeech {
    private final class Models: @unchecked Sendable {
        let pointer: OpaquePointer
        init(_ pointer: OpaquePointer) { self.pointer = pointer }
        deinit { tinyasr_free(pointer) }
    }

    private static let language = "zh"
    private let source: LocalSpeech
    private var models: Models?

    public init() { source = .shared }
    init(source: LocalSpeech) { self.source = source }

    /// Downloads the model when it is not there yet, see `AIService.speechDownload`.
    public func prepare() async throws {
        guard models == nil else { return }
        let files = try await source.files(Self.language)
        var reason = [CChar](repeating: 0, count: 512)
        guard let pointer = tinyasr_load_file(files.model.path, files.voice.path, &reason, reason.count) else { throw Self.problem(reason) }
        tinyasr_set_threads(pointer, 2)
        models = Models(pointer)
    }

    /// `samples`: mono at 16 kHz. `speechEnd`: seconds until the voice stops; the model likes to make up words for the
    /// silence after it. `hints`: what is likely to be said.
    public func recognise(_ samples: [Float], speechEnd: Double, hints: [String]) throws -> String {
        guard let models else { throw AIProblem.engine }
        var reason = [CChar](repeating: 0, count: 512)
        guard let file = tinyasr_file_new(models.pointer, Self.language, 0, &reason, reason.count) else { throw Self.problem(reason) }
        defer { tinyasr_file_free(file) }
        tinyasr_file_set_context(file, hints.joined(separator: " "), nil, nil, 0)
        tinyasr_file_push(file, samples, samples.count)
        tinyasr_file_finish(file)
        var text = ""
        while let piece = tinyasr_file_next(file) {
            for word in try JSONDecoder().decode([LocalSpeech.Word].self, from: Data(bytes: piece, count: strlen(piece))) where word.start < speechEnd {
                text += (word.join == true || text.isEmpty ? "" : " ") + word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return text
    }

    private static func problem(_ reason: [CChar]) -> AIProblem {
        Log.warn("ai", "command speech: " + reason.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
        return .engine
    }
}
#endif
