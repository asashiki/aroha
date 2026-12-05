import Foundation
import Security

/// Emby access tokens live only in the macOS Keychain (login keychain, default ACL: this app only).
///
/// M1 note: Aroha is ad-hoc signed (no Developer ID), so every new build is a new code identity and macOS
/// asks once per build whether Aroha may read the item ("始终允许"). Reads never block the UI: callers use
/// `get(account:timeout:)`, and while the prompt is pending the library keeps showing the local snapshot.
public enum Keychain {
    static let service = "win.aroha.emby"
    static func acct(_ a: String) -> String { a }

    public static func set(_ secret: String, account: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: acct(account)]
        var add = base
        add[kSecValueData as String] = Data(secret.utf8)
        add[kSecAttrLabel as String] = "Aroha · Emby token"
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    public static func get(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: acct(account), kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne,
                                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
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
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: acct(account),
                       kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail] as CFDictionary)
    }
}
