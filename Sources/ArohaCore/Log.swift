import Foundation
import os

/// App log: unified logging (subsystem win.aroha.player) + a rolling file in ~/Library/Logs/Aroha/aroha.log.
/// Never log tokens or passwords; `Log.redact` strips `api_key=` / `X-Emby-Token` / `X-Plex-Token` values.
public enum Log {
    public enum Level: String, Sendable { case debug, info, warn, error }

    /// Unit tests provoke errors. Those don't belong in the log, or the settings, of whoever runs them.
    static let isUnitTest = ["swiftpm-testing-helper", "xctest"].contains(ProcessInfo.processInfo.processName)
    private static let file = isUnitTest ? nil : FileSink()

    public static func debug(_ tag: String, _ message: @autoclosure () -> String) { write(.debug, tag, message()) }
    public static func info(_ tag: String, _ message: @autoclosure () -> String) { write(.info, tag, message()) }
    public static func warn(_ tag: String, _ message: @autoclosure () -> String) { write(.warn, tag, message()) }
    public static func error(_ tag: String, _ message: @autoclosure () -> String) { write(.error, tag, message()) }

    public static func write(_ level: Level, _ tag: String, _ message: String) {
        let text = redact(message)
        let logger = Logger(subsystem: "win.aroha.player", category: tag)
        switch level {
        case .debug: logger.debug("\(text, privacy: .public)")
        case .info: logger.info("\(text, privacy: .public)")
        case .warn: logger.warning("\(text, privacy: .public)")
        case .error: logger.error("\(text, privacy: .public)")
        }
        if level != .debug { file?.append("\(Date().formatted(.iso8601)) [\(level.rawValue)] [\(tag)] \(text)\n") }
    }

    private static let secretPattern = try! NSRegularExpression(
        pattern: "(api_key|x-emby-token|x-plex-token|access_token|token|password|pw)([=:]\\s*\"?)[^&\\s\",]+",
        options: [.caseInsensitive])

    public static func redact(_ s: String) -> String {
        secretPattern.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "$1$2•••")
    }

    public static var fileURL: URL { ArohaPaths.logs.appendingPathComponent("aroha.log") }

    private final class FileSink: @unchecked Sendable {
        private let queue = DispatchQueue(label: "win.aroha.log")
        func append(_ line: String) {
            queue.async {
                let url = Log.fileURL
                if let h = try? FileHandle(forWritingTo: url) {
                    defer { try? h.close() }
                    if (try? h.seekToEnd()) ?? 0 > 5_000_000 {
                        try? h.truncate(atOffset: 0)
                    }
                    try? h.write(contentsOf: Data(line.utf8))
                } else {
                    try? Data(line.utf8).write(to: url)
                }
            }
        }
    }
}
