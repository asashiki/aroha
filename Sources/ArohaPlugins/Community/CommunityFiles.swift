import Foundation

/// v1's files under `~/Library/Application Support/Aroha` (same folder as `ArohaPaths.appSupport`), so Bangumi tokens,
/// maps, danmaku matches and the relay config carry over. Foundation only (also compiled standalone by the net checks).
enum CommunityFiles {
    static var dir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Aroha", isDirectory: true)
    }

    static func url(_ name: String) -> URL { dir.appendingPathComponent(name) }

    /// A secret file (0600), trimmed; nil when missing or empty.
    static func readSecret(_ name: String) -> String? {
        guard let s = try? String(contentsOf: url(name), encoding: .utf8) else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    static func writeSecret(_ name: String, _ value: String?) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let u = url(name)
        guard let value, !value.isEmpty else { try? FileManager.default.removeItem(at: u); return }
        try Data(value.utf8).write(to: u, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }

    static func read<T: Decodable>(_ type: T.Type, _ name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    static func write<T: Encodable>(_ value: T, _ name: String) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? JSONEncoder().encode(value).write(to: url(name), options: .atomic)
    }

    static func remove(_ name: String) { try? FileManager.default.removeItem(at: url(name)) }
}
