import Foundation
import Security

/// Emby access tokens. Stored in a per-user file (~/Library/Application Support/Aroha/credentials/, dir 0700,
/// files 0600) so that rebuilding the ad-hoc signed app does not trigger a Keychain prompt on every build.
/// Tokens saved by older builds are read from the Keychain once (one prompt), then migrated to the file.
public enum Keychain {
    static let service = "win.aroha.emby"
    static func acct(_ a: String) -> String { a }

    static var dir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Aroha/credentials", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        return u
    }
    static func file(_ account: String) -> URL {
        let safe = account.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" ? $0 : "_" }
        return dir.appendingPathComponent(String(safe))
    }

    public static func set(_ secret: String, account: String) -> Bool {
        let f = file(account)
        guard FileManager.default.createFile(atPath: f.path, contents: Data(secret.utf8), attributes: [.posixPermissions: 0o600]) else { return false }
        return true
    }

    public static func get(account: String) -> String? {
        if let d = FileManager.default.contents(atPath: file(account).path), let v = String(data: d, encoding: .utf8), !v.isEmpty { return v }
        // One-time migration from the Keychain (older builds).
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: acct(account), kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
              let v = String(data: d, encoding: .utf8) else { return nil }
        _ = set(v, account: account)
        return v
    }

    /// Writes can block too (e.g. the login keychain locked while the screen is locked). nil = timed out.
    public static func set(_ secret: String, account: String, timeout: TimeInterval) -> Bool? {
        var ok = false
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { ok = set(secret, account: account); sem.signal() }
        return sem.wait(timeout: .now() + timeout) == .timedOut ? nil : ok
    }

    /// Keychain reads can wait on a user prompt (or hang while the screen is locked); never wait forever.
    public static func get(account: String, timeout: TimeInterval) -> (value: String?, timedOut: Bool) {
        var v: String?
        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async { v = get(account: account); sem.signal() }
        if sem.wait(timeout: .now() + timeout) == .timedOut { return (nil, true) }
        return (v, false)
    }

    public static func delete(account: String) {
        try? FileManager.default.removeItem(at: file(account))
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: acct(account),
                       kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail] as CFDictionary)
    }
}
