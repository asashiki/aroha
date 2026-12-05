import Foundation

/// Per-show playback choices the user made by hand (recipe, interpolation on/off), keyed by show:
/// Emby series (or the item itself for movies) per server, or the folder for local files.
/// Shows the user never touched keep following `auto`.
public final class RecipeMemory: @unchecked Sendable {
    public struct Choice: Codable, Equatable, Sendable {
        public var recipe: String?; public var interp: Bool?
        public init(recipe: String? = nil, interp: Bool? = nil) { self.recipe = recipe; self.interp = interp }
    }

    public static let shared = RecipeMemory(file: ArohaPaths.support.appendingPathComponent("show-settings.json"))
    private let file: URL
    private var map: [String: Choice]
    private let lock = NSLock()

    public init(file: URL) {
        self.file = file
        map = (try? JSONDecoder().decode([String: Choice].self, from: Data(contentsOf: file))) ?? [:]
    }

    public static func key(server: String, seriesId: String?, itemId: String) -> String { "emby:\(server):\(seriesId ?? itemId)" }
    /// Local files: folder + show name guessed from the file name, so one downloads folder holding several
    /// shows doesn't share one setting. Falls back to the folder when nothing name-like is left.
    public static func key(file path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        let name = showName(fromFile: (path as NSString).lastPathComponent)
        return name.isEmpty ? "dir:" + dir : "dir:\(dir)#\(name)"
    }

    /// "[Group] Bocchi the Rock! - 05 [1080p][HEVC].mkv" → "bocchi the rock!"
    public static func showName(fromFile file: String) -> String {
        var s = (file as NSString).deletingPathExtension
        let rx: [String] = [
            #"\[[^\]]*\]"#, #"【[^】]*】"#, #"\([^)]*\)"#,                         // [group] 【tag】 (info)
            #"(?i)\bS\d{1,2}\s*E\d{1,4}\b.*$"#,                               // S01E02 …
            #"(?i)\b(EP?|Episode)\s*\d{1,4}\b.*$"#,                            // EP02 / E02 …
            #"第\s*\d{1,4}\s*[话話集].*$"#,                                       // 第02话 …
            #"\s[-–]\s*\d{1,4}(v\d)?\b.*$"#,                                   // " - 02" …
            #"(?i)\b(1080p|720p|2160p|4k|x26[45]|hevc|avc|web-?dl|bdrip|bluray)\b.*$"#,
            #"[\s._-]+\d{1,4}(v\d)?$"#,                                          // trailing " 02"
        ]
        for r in rx { s = s.replacingOccurrences(of: r, with: " ", options: .regularExpression) }
        s = s.replacingOccurrences(of: #"[._]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -–")).lowercased()
        return s.allSatisfy(\.isNumber) ? "" : s
    }

    public func get(_ k: String) -> Choice? { lock.withLock { map[k] } }

    public func remember(_ k: String, recipe: String? = nil, interp: Bool? = nil) {
        lock.withLock {
            var c = map[k] ?? Choice()
            if let r = recipe { c.recipe = r == "auto" ? nil : r }
            if let i = interp { c.interp = i }
            map[k] = (c.recipe == nil && c.interp == nil) ? nil : c
            try? JSONEncoder().encode(map).write(to: file, options: .atomic)
        }
    }
}
