import Foundation
import Testing
@testable import ArohaCore

@Test func serverAccountEffectiveNameAndV1Compat() throws {
    var a = ServerAccount(id: "srv1", kind: .emby, name: "Origin", url: "https://e.example", userId: "u1", userName: "alice", tokenRef: "t1")
    #expect(a.effectiveName == "Origin")

    a.displayName = "   "
    #expect(a.effectiveName == "Origin")

    a.displayName = "  家里影音  "
    #expect(a.effectiveName == "家里影音")

    // v1 JSON has neither `kind` nor `displayName`.
    let v1JSON = Data(#"{"id":"srv0","name":"OldEmby","url":"https://old.example","userId":"u0"}"#.utf8)
    let decodedV1 = try JSONDecoder().decode(ServerAccount.self, from: v1JSON)
    #expect(decodedV1.kind == .emby)
    #expect(decodedV1.displayName == nil)
    #expect(decodedV1.effectiveName == "OldEmby")

    // v2 round-trip preserves `displayName`.
    let encoded = try JSONEncoder().encode(a)
    let decodedV2 = try JSONDecoder().decode(ServerAccount.self, from: encoded)
    #expect(decodedV2.displayName == "  家里影音  ")
    #expect(decodedV2.effectiveName == "家里影音")
}

@Test func credentialsSafeFileNameBlocksTraversal() {
    let bad = Credentials.safeFileName("../../etc/passwd")
    #expect(!bad.contains(".."))
    #expect(!bad.contains("/"))
    #expect(!bad.hasPrefix("."))
    #expect(Credentials.safeFileName("srv1#abc") == "srv1_abc")
    #expect(Credentials.safeFileName("...") == "_empty")
}

@MainActor
@Test func settingsBackupRoundTrip() throws {
    let suiteA = "win.aroha.test.backup.a.\(UUID().uuidString)"
    let suiteB = "win.aroha.test.backup.b.\(UUID().uuidString)"
    let srcDefaults = UserDefaults(suiteName: suiteA)!
    let dstDefaults = UserDefaults(suiteName: suiteB)!
    defer {
        srcDefaults.removePersistentDomain(forName: suiteA)
        dstDefaults.removePersistentDomain(forName: suiteB)
    }

    srcDefaults.set("dark", forKey: SettingKey.appearanceMode.rawValue)
    srcDefaults.set("original", forKey: SettingKey.artworkQuality.rawValue)
    srcDefaults.set(2048, forKey: SettingKey.artworkCacheMB.rawValue)
    srcDefaults.set(true, forKey: SettingKey.autoSkipIntro.rawValue)
    srcDefaults.set(1.25, forKey: SettingKey.subtitleScale.rawValue)
    srcDefaults.set("ignored", forKey: "unrecognized.random.key")

    let accounts = [
        ServerAccount(id: "s1", kind: .emby, name: "Home", url: "https://home.example", userId: "u1", userName: "me", tokenRef: "secret_ref_1", displayName: "客厅"),
    ]

    let data = try SettingsBackup.exportJSON(includeServers: true, defaults: srcDefaults, accounts: accounts)
    let exportedText = String(decoding: data, as: UTF8.self)
    #expect(!exportedText.contains("secret_ref_1"))

    let existingLocal = [
        ServerAccount(id: "s1", kind: .emby, name: "Home", url: "https://home.example", userId: "u1", userName: "me", tokenRef: "local_ref_keep"),
    ]
    var importedAccounts: [ServerAccount] = []
    let summary = try SettingsBackup.importJSON(data, defaults: dstDefaults, existingAccounts: existingLocal) { importedAccounts.append($0) }

    #expect(summary.settingsCount == 5)
    #expect(summary.serversImported == 1)
    #expect(dstDefaults.string(forKey: SettingKey.appearanceMode.rawValue) == "dark")
    #expect(dstDefaults.string(forKey: SettingKey.artworkQuality.rawValue) == "original")
    #expect(dstDefaults.integer(forKey: SettingKey.artworkCacheMB.rawValue) == 2048)
    #expect(dstDefaults.bool(forKey: SettingKey.autoSkipIntro.rawValue) == true)
    #expect(dstDefaults.double(forKey: SettingKey.subtitleScale.rawValue) == 1.25)
    #expect(dstDefaults.object(forKey: "unrecognized.random.key") == nil)

    #expect(importedAccounts.count == 1)
    #expect(importedAccounts[0].effectiveName == "客厅")
    #expect(importedAccounts[0].tokenRef == "local_ref_keep")

    // Without servers
    let noServersData = try SettingsBackup.exportJSON(includeServers: false, defaults: srcDefaults, accounts: accounts)
    var importedNone: [ServerAccount] = []
    let summary2 = try SettingsBackup.importJSON(noServersData, defaults: dstDefaults, existingAccounts: []) { importedNone.append($0) }
    #expect(summary2.settingsCount == 5)
    #expect(summary2.serversImported == 0)
    #expect(importedNone.isEmpty)

    // Invalid JSON throws MediaServerError.decoding
    #expect(throws: MediaServerError.self) {
        _ = try SettingsBackup.importJSON(Data("not json".utf8), defaults: dstDefaults, existingAccounts: []) { _ in }
    }
}
