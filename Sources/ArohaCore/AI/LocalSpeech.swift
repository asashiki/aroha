#if os(macOS)
import CTinyASR
#endif
import Foundation
import os

/// Speech recognition on this Mac (TinyASR): free, nothing to fill in, and the sound stays here. The model of a language
/// is downloaded when it is first needed.
public final class LocalSpeech: Sendable {
    public static let shared = LocalSpeech(folder: ArohaPaths.appSupport.appendingPathComponent("SpeechModels", isDirectory: true))

    /// The languages of one file.
    struct Model: Sendable {
        let languages: [String]
        let file: PinnedFile
    }

    static let models = [
        Model(languages: ["ja"], file: file("ja.tzf", "a26b9d0a81371d26fd8bb53feff6488051496d9843da86a74f5838dc560b6da8", 43_302_166)),
        Model(languages: ["en", "ru"], file: file("en-ru-uk.tzf", "78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69", 38_257_705)),
        Model(languages: ["zh"], file: file("zh.tzf", "77e634e6b16298862169df056b9f279dc9d4fd13f982eccc4f690c86a35e1bdd", 49_852_403)),
        Model(languages: ["ko"], file: file("ko.tzf", "e35c44fd5da9f41daed7a7a2f18ef5cf3c00946a828de698258a28dce367dc4b", 42_241_406)),
        Model(languages: ["fr", "de"], file: file("fr-de.tzf", "18d414e8063fc51930fde88790432d1072043f8a23962c494371471d3cdbb4dc", 37_013_290)),
        Model(languages: ["es", "pt", "it"], file: file("en-es-it-pt.tzf", "93d31b5893148bc52012611ad0075fd84d1b51eee5b32bac8fca39fa1c8afdf3", 36_923_569)),
        Model(languages: ["th"], file: file("th-lo.tzf", "2d80ed75a6ac3e7e7bf7a584f8ec3c879e82f100e5d0a5559147623e1764a42e", 41_183_271)),
        Model(languages: ["vi"], file: file("vi.tzf", "6c4f2ad58ad6444bae8c636c98d0ed6ef8305f266bac5769d948dcb366ade31f", 41_179_177)),
        Model(languages: ["hi"], file: file("hi-mr-ur.tzf", "8b936c34c4aa1857425c016e5e304db87419129d3509835fd539ade5ddd4a133", 42_916_681)),
        Model(languages: ["ar"], file: file("ar.tzf", "9d7104277ee5cb5e6e2b66ad135ea1eea841ea43b1eb4108227e1ad47bcfaf41", 47_732_701)),
    ]
    /// Tells where somebody speaks.
    static let voice = file("silero_vad.onnx", "f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31", 2_204_103)
    /// Tells which language it is.
    static let detector = file("tinylid.bin", "fd4535843d26625a3267b5ca269e145007c62188da718672930bb409653e64bc", 4_443_098)

    private static func file(_ name: String, _ sha256: String, _ size: Int64) -> PinnedFile {
        PinnedFile(addresses: ["https://github.com/asashiki/tinyasr/releases/download/aroha-1/" + name], sha256: sha256, size: size)
    }

    private let folder: URL
    private let progress = OSAllocatedUnfairLock<Double?>(initialState: nil)

    init(folder: URL) { self.folder = folder }

    // MARK: Models

    /// 0...1 while a model is being downloaded.
    public var download: Double? { progress.withLock { $0 } }

    /// Bytes the models take up.
    public var size: Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    public func removeModels() throws {
        if FileManager.default.fileExists(atPath: folder.path) { try FileManager.default.removeItem(at: folder) }
    }

    private func get(_ files: [PinnedFile]) async throws -> [URL] {
        let all = Double(files.reduce(0) { $0 + $1.size })
        defer { progress.withLock { $0 = nil } }
        var found: [URL] = [], before: Int64 = 0
        for file in files {
            let done = before
            found.append(try await PinnedDownload.fetch(file, into: folder, stall: .seconds(10)) { [progress] bytes in
                progress.withLock { $0 = Double(done + bytes) / all }
            })
            before += file.size
        }
        return found
    }

    /// What recognising `language` takes, downloaded when it is not there yet.
    func files(_ language: String) async throws -> (voice: URL, model: URL) {
        guard let model = Self.models.first(where: { $0.languages.contains(language) }) else { throw AIProblem.language }
        let files = try await get([Self.voice, model.file])
        return (files[0], files[1])
    }

    // MARK: Recognising

    /// `samples`: 16 kHz. `language`: nil to find out. `spoken`: how surely each language was heard in the film so far, so
    /// that one song in English doesn't turn a Japanese film into an English one.
    func transcribe(_ samples: [Int16], language: String?, spoken: [String: Double]) async throws -> AIService.Transcript {
        var spoken = spoken, language = language
        if language == nil {
            let files = try await get([Self.voice, Self.detector])
            if let heard = try await Self.work({ try Self.detect(samples, voice: files[0], detector: files[1]) }) {
                spoken[heard.language, default: 0] += heard.sureness
            }
            language = spoken.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
        guard let language else { return AIService.Transcript(segments: [], spoken: spoken) }
        let files = try await files(language)
        let words = try await Self.work { try Self.recognise(samples, language, voice: files.voice, model: files.model) }
        return AIService.Transcript(segments: Self.lines(words), spoken: spoken)
    }

    /// Away from the threads that must not wait, and behind whatever plays.
    private static func work<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
        let task = Task.detached(priority: .utility, operation: body)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    #if os(macOS)
    private static func detect(_ samples: [Int16], voice: URL, detector: URL) throws -> (language: String, sureness: Double)? {
        let model = try Data(contentsOf: detector).withUnsafeBytes { tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard let model else { throw AIProblem.engine }
        defer { tinylid_free(model) }
        let known = try Data(contentsOf: voice).withUnsafeBytes { tinylid_set_vad(model, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }
        guard known == 0 else { throw AIProblem.engine }
        var name = [CChar](repeating: 0, count: 32), sureness: Float = 0
        let sound = samples.map { Float($0) / 32768 }
        let found = tinylid_detect(model, sound, sound.count, models.flatMap(\.languages).joined(separator: ","), &name, name.count, &sureness)
        guard found >= 0 else { throw AIProblem.engine }
        return found == 1 ? (name.withUnsafeBufferPointer { String(cString: $0.baseAddress!) }, Double(sureness)) : nil
    }
    #else
    // The engine is built for the Mac alone.
    private static func detect(_ samples: [Int16], voice: URL, detector: URL) throws -> (language: String, sureness: Double)? { throw AIProblem.engine }
    #endif

    struct Word: Decodable, Sendable {
        var text: String
        var start: Double
        var end: Double
        /// Written without a space before it.
        var join: Bool?
    }

    #if os(macOS)
    private static func recognise(_ samples: [Int16], _ language: String, voice: URL, model: URL) throws -> [Word] {
        var reason = [CChar](repeating: 0, count: 512)
        func problem() -> AIProblem {
            Log.warn("ai", "local speech: " + reason.withUnsafeBufferPointer { String(cString: $0.baseAddress!) })
            return .engine
        }
        guard let models = tinyasr_load_file(model.path, voice.path, &reason, reason.count) else { throw problem() }
        defer { tinyasr_free(models) }
        tinyasr_set_threads(models, 2)
        guard let file = tinyasr_file_new(models, language, 0, &reason, reason.count) else { throw problem() }
        defer { tinyasr_file_free(file) }

        var words: [Word] = []
        func take() throws {
            while let piece = tinyasr_file_next(file) {
                try Task.checkCancellation()
                words += try JSONDecoder().decode([Word].self, from: Data(bytes: piece, count: strlen(piece)))
            }
        }
        for start in stride(from: 0, to: samples.count, by: WaveFile.rate) {
            let second = samples[start..<min(start + WaveFile.rate, samples.count)].map { Float($0) / 32768 }
            tinyasr_file_push(file, second, second.count)
            try take()
        }
        tinyasr_file_finish(file)
        try take()
        return words
    }
    #else
    private static func recognise(_ samples: [Int16], _ language: String, voice: URL, model: URL) throws -> [Word] { throw AIProblem.engine }
    #endif

    // MARK: Lines

    /// One line for each sentence, and a new one after a pause.
    static func lines(_ words: [Word]) -> [AIService.Segment] {
        var lines: [AIService.Segment] = []
        for word in words {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let last = lines.last, word.start - last.end < 0.8, !endsSentence(last.text) {
                lines[lines.count - 1].text += (word.join == true ? "" : " ") + text
                lines[lines.count - 1].end = max(last.end, word.end)
            } else {
                lines.append(.init(start: word.start, end: word.end, text: text))
            }
        }
        return lines
    }

    private static func endsSentence(_ text: String) -> Bool {
        let text = text.trimmingCharacters(in: CharacterSet(charactersIn: "\"”’」』)）"))
        guard let last = text.last, "。？！.?!…؟।".contains(last) else { return false }
        return text.firstMatch(of: /(?i)(^|\s)(mr|mrs|ms|dr|st)\.$/) == nil
    }
}
