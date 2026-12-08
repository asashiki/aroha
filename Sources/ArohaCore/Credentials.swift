import Foundation

/// Tokens as 0600 files under `credentials/` (v1 layout: file name = `tokenRef`). Values never leave this type except
/// to the client that needs them.
public enum Credentials {
    public static func read(_ ref: String) -> String? {
        guard let data = try? Data(contentsOf: url(ref)) else { return nil }
        let s = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    public static func write(_ ref: String, _ token: String) throws {
        let u = url(ref)
        try Data(token.utf8).write(to: u, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: u.path)
    }

    public static func delete(_ ref: String) { try? FileManager.default.removeItem(at: url(ref)) }

    /// A secret for a plugin or service (e.g. "bangumi"), stored the same way.
    public static func secret(_ name: String) -> String? { read("secret_\(name)") }
    public static func setSecret(_ name: String, _ value: String?) {
        if let value { try? write("secret_\(name)", value) } else { delete("secret_\(name)") }
    }

    private static func url(_ ref: String) -> URL {
        // v1 wrote refs like "<serverId>#<suffix>" to files named "<serverId>_<suffix>".
        let safe = ref.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "#", with: "_")
        return ArohaPaths.credentials.appendingPathComponent(safe)
    }
}
