import Foundation
import Security

/// Emby access tokens live only in the macOS Keychain (login keychain, this user only).
///
/// M1 note: Aroha is ad-hoc signed (no Developer ID), so its code identity changes on every build and a
/// default-ACL item would trigger a blocking "allow access" prompt after each rebuild. The item is therefore
/// created with an ACL that lets this user's processes decrypt it without a prompt (like `security -A`).
/// Reads never show UI: on failure the app asks the user to sign in again. Switch to the default ACL
/// (or the data-protection keychain) once Aroha is signed with a stable team identity.
public enum Keychain {
    static let service = "win.aroha.emby"
    static func acct(_ a: String) -> String { a + "#m1" }

    public static func set(_ secret: String, account: String) -> Bool {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service, kSecAttrAccount as String: acct(account)]
        var del = base; del[kSecUseAuthenticationUI as String] = kSecUseAuthenticationUIFail
        SecItemDelete(del as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(secret.utf8)
        add[kSecAttrLabel as String] = "Aroha · Emby token"
        if let access = openAccess() { add[kSecAttrAccess as String] = access }
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    @available(macOS, deprecated: 10.10)
    private static func openAccessImpl() -> SecAccess? {
        var access: SecAccess?
        guard SecAccessCreate("Aroha · Emby token" as CFString, nil, &access) == errSecSuccess, let a = access else { return nil }
        if let acls = SecAccessCopyMatchingACLList(a, kSecACLAuthorizationDecrypt) as? [SecACL] {
            for acl in acls { SecACLSetContents(acl, nil, "Aroha · Emby token" as CFString, []) }   // nil app list = no prompt
        }
        return a
    }
    private static func openAccess() -> SecAccess? { openAccessImpl() }

    public static func get(account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: acct(account), kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne,
                                kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public static func delete(account: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                       kSecAttrAccount as String: acct(account),
                       kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail] as CFDictionary)
    }
}
